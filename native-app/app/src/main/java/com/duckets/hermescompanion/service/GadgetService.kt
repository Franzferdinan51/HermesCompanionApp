package com.duckets.hermescompanion.service

import android.content.Context
import com.duckets.hermescompanion.data.ActivityLog
import com.duckets.hermescompanion.data.CardStore
import com.duckets.hermescompanion.data.ChatStore
import com.duckets.hermescompanion.data.DisplayCardState
import com.duckets.hermescompanion.data.InteractiveCardStore
import com.duckets.hermescompanion.data.SecureHermesCredentialStore
import com.duckets.hermescompanion.data.SecureStore
import com.duckets.hermescompanion.data.SettingsStore
import com.duckets.hermescompanion.data.StagePose
import com.duckets.hermescompanion.data.StageStore
import com.duckets.hermescompanion.executor.CommandExecutor
import com.duckets.hermescompanion.protocol.HermesBinaryFrame
import com.duckets.hermescompanion.protocol.HermesConnectionState
import com.duckets.hermescompanion.protocol.HermesGadgetClient
import com.duckets.hermescompanion.protocol.HermesMessage
import com.duckets.hermescompanion.protocol.HermesProfileEntry
import com.duckets.hermescompanion.protocol.HermesProtocol
import com.duckets.hermescompanion.voice.SpokenPlayer
import com.duckets.hermescompanion.voice.TtsRouter
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** UI-facing link state (mirrors the Dart GadgetService getters). */
enum class LinkState { STOPPED, CONNECTING, WAITING, CONNECTED, UNPAIRED }

/**
 * Port of GadgetService (service.dart): owns the gadget client, turns
 * gateway traffic into chat/stage/card state, runs device actions
 * through the CommandExecutor, routes approval prompts, and plays
 * spoken replies. The connection loop lives here so the foreground
 * service keeps it alive in the background.
 */
class GadgetService(
    private val context: Context,
    private val settings: SettingsStore,
    private val secure: SecureStore,
    private val chat: ChatStore,
    private val stage: StageStore,
    private val displayCards: CardStore,
    val interactiveCards: InteractiveCardStore,
    private val activity: ActivityLog,
    val approvals: ApprovalManager,
    private val spokenPlayer: SpokenPlayer,
    private val tts: TtsRouter,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var collectJob: Job? = null

    /** Late-bound to break the service <-> executor construction cycle. */
    lateinit var executor: CommandExecutor

    val client: HermesGadgetClient = HermesGadgetClient(
        scope = scope,
        store = SecureHermesCredentialStore(secure),
        host = settings.loadGatewayHost() ?: HermesProtocol.DEFAULT_HOST,
        port = settings.loadGatewayPort() ?: HermesProtocol.DEFAULT_PORT,
        firmware = "0.2.1",
        capsProvider = { defaultCaps() },
        actionsProvider = {
            if (::executor.isInitialized) {
                executor.advertisedActions(screenWidth(), screenHeight())
            } else {
                JSONArray()
            }
        },
        profile = settings.loadLastProfile(),
    )

    private val _linkState = MutableStateFlow(LinkState.STOPPED)
    val linkState: StateFlow<LinkState> = _linkState.asStateFlow()

    private val _statusDetail = MutableStateFlow("")
    val statusDetail: StateFlow<String> = _statusDetail.asStateFlow()

    val pairing: StateFlow<HermesMessage.Pairing?> = client.pairing

    private val _workingStatus = MutableStateFlow("")
    val workingStatus: StateFlow<String> = _workingStatus.asStateFlow()

    private val _notices = MutableSharedFlow<String>(extraBufferCapacity = 16)
    val notices: SharedFlow<String> = _notices.asSharedFlow()

    private val _currentChoice = MutableStateFlow<HermesMessage.Choice?>(null)
    val currentChoice: StateFlow<HermesMessage.Choice?> = _currentChoice.asStateFlow()

    val profiles: StateFlow<List<HermesProfileEntry>> = client.profileRosterFlow

    private val _currentProfile = MutableStateFlow<String?>(settings.loadLastProfile())
    val currentProfile: StateFlow<String?> = _currentProfile.asStateFlow()

    private val _profileThumbs = MutableStateFlow<Map<String, ByteArray>>(emptyMap())
    val profileThumbs: StateFlow<Map<String, ByteArray>> = _profileThumbs.asStateFlow()

    @Volatile var commandsRun: Int = 0
        private set
    @Volatile var resultsSent: Int = 0
        private set
    @Volatile var lastCommandResult: String = ""
        private set

    val isRegistered: Boolean
        get() = client.state == HermesConnectionState.CONNECTED && client.paired

    private class ByteSink(val meta: HermesMessage.Stream) {
        val buffer = ByteArrayOutputStream()
    }

    private val audioSinks = mutableMapOf<Int, ByteSink>()
    private val faceSinks = mutableMapOf<Int, ByteSink>()
    private val thumbSinks = mutableMapOf<Int, ByteSink>()
    private val audioTurns = mutableSetOf<String>()

    init {
        interactiveCards.onChoice = { choice ->
            scope.launch { sendChat(choice.label) }
        }
    }

    // -- lifecycle ------------------------------------------------------------

    fun start() {
        if (collectJob?.isActive == true) {
            client.start()
            return
        }
        collectJob = scope.launch {
            launch { client.states.collect { onClientState(it) } }
            launch { client.messages.collect { onMessage(it) } }
            launch { client.binaryFrames.collect { onBinaryFrame(it) } }
            launch {
                client.profileUpdates.collect { update ->
                    if (update.error != null) {
                        _notices.tryEmit("profile switch failed: ${update.error}")
                    } else if (update.profile != null) {
                        _currentProfile.value = update.profile
                        settings.saveLastProfile(update.profile)
                    }
                }
            }
            launch {
                client.profileRosterFlow.collect { roster ->
                    val current = client.currentProfile
                    if (current != null) {
                        _currentProfile.value = current
                        settings.saveLastProfile(current)
                    } else if (roster.isNotEmpty()) {
                        _currentProfile.value = roster.first().id
                    }
                }
            }
        }
        client.start()
        activity.log("link", "connecting to ${client.host}:${client.port}")
    }

    fun stop() {
        client.stop()
        collectJob?.cancel()
        collectJob = null
        _linkState.value = LinkState.STOPPED
    }

    /** Rebuild the connection after gateway host/port changed in Settings. */
    fun restart() {
        stop()
        client.host = settings.loadGatewayHost() ?: HermesProtocol.DEFAULT_HOST
        client.port = settings.loadGatewayPort() ?: HermesProtocol.DEFAULT_PORT
        start()
    }

    private fun onClientState(state: HermesConnectionState) {
        _linkState.value = when (state) {
            HermesConnectionState.CONNECTED -> LinkState.CONNECTED
            HermesConnectionState.PAIRING -> LinkState.UNPAIRED
            HermesConnectionState.CONNECTING,
            HermesConnectionState.HANDSHAKING -> LinkState.CONNECTING
            HermesConnectionState.DISCONNECTED -> LinkState.STOPPED
        }
        _statusDetail.value = when (state) {
            HermesConnectionState.CONNECTED -> "connected"
            HermesConnectionState.PAIRING -> "waiting for pairing approval"
            HermesConnectionState.CONNECTING -> "connecting"
            HermesConnectionState.HANDSHAKING -> "handshaking"
            HermesConnectionState.DISCONNECTED -> "disconnected"
        }
        if (state == HermesConnectionState.CONNECTED) {
            stage.setPose(StagePose.IDLE)
            maybeSendIntro()
        }
    }

    private fun maybeSendIntro() {
        if (settings.loadIntroSent()) return
        settings.saveIntroSent(true)
        scope.launch { sendChat(INTRO_MESSAGE) }
    }

    // -- outbound chat --------------------------------------------------------

    /**
     * Port of sendChat: posts text to the gateway. Like the Dart build,
     * attachment bytes are NOT uploaded over the gadget link (the Dart
     * sendChat ignores its attachments parameter beyond an empty-text
     * fallback label); parity is kept deliberately.
     */
    fun sendChat(
        message: String,
        attachmentPath: String? = null,
        attachmentMime: String? = null,
        attachmentName: String? = null,
    ): JSONObject {
        if (!isRegistered) {
            return JSONObject().put("ok", false).put("error", "not connected to Hermes")
        }
        var text = message
        if (text.isBlank() && attachmentMime != null) {
            text = when {
                attachmentMime.startsWith("audio/") -> "Voice note"
                attachmentMime.startsWith("image/") -> "Photo"
                else -> "Attachment"
            }
        }
        if (text.isBlank()) {
            return JSONObject().put("ok", false).put("error", "empty message")
        }
        chat.addUser(text, attachmentPath, attachmentMime, attachmentName)
        val id = client.sendText(text)
        return JSONObject().put("ok", true).put("id", id)
    }

    /** Voice note: WAV from the bridge -> PCM uplink to gateway STT. */
    fun sendVoiceNote(wav: ByteArray, interpret: Boolean = false): Boolean {
        if (!isRegistered) return false
        val pcm = pcmFromWav(wav)
        client.sendAudioUtterance(pcm, rate = 16000, interpret = interpret)
        return true
    }

    /** Runs one command locally (UI transport buttons); fire-and-forget. */
    fun executorRun(name: String, params: Map<String, Any?>) {
        scope.launch {
            if (::executor.isInitialized) {
                val args = JSONObject()
                for ((key, value) in params) {
                    args.put(key, value ?: JSONObject.NULL)
                }
                executor.run(name, args, null)
            }
        }
    }

    fun cancelTurn() = client.cancelTurn()

    fun newSession() {
        client.newSession()
        chat.clear()
    }

    fun selectProfile(id: String) = client.selectProfile(id)

    fun replyChoice(id: String, index: Int) {
        client.replyChoice(id, index)
        if (_currentChoice.value?.id == id) _currentChoice.value = null
    }

    // -- inbound --------------------------------------------------------------

    private fun onMessage(message: HermesMessage) {
        when (message) {
            is HermesMessage.TurnStart -> {
                chat.beginAssistant(message.turn)
                stage.setPose(StagePose.THINKING)
            }
            is HermesMessage.Transcript -> {
                chat.addUser(message.text)
            }
            is HermesMessage.Status -> {
                _workingStatus.value = message.text
                poseForStatus(message.text)?.let { stage.setPose(it) }
            }
            is HermesMessage.ReplyDelta -> {
                chat.appendDelta(message.turn, message.text)
                if (message.text.isNotBlank()) stage.setPose(StagePose.SPEAKING)
            }
            is HermesMessage.Reply -> {
                val hasAudio = message.turn in audioTurns
                chat.setFinal(message.turn, message.text, hasAudio)
                stage.setCaption(message.text)
                if (!message.interim && !hasAudio) maybeSpeak(message.text)
            }
            is HermesMessage.TurnEnd -> {
                chat.finishTurn(message.turn)
                _workingStatus.value = ""
                stage.setPose(StagePose.IDLE)
            }
            is HermesMessage.Notice -> {
                activity.log("notice", message.text)
                _notices.tryEmit(message.text)
            }
            is HermesMessage.Display -> {
                displayCards.show(
                    DisplayCardState(
                        title = message.title,
                        body = message.body,
                        items = message.items,
                        progress = message.progress,
                        qr = message.qr,
                        cardId = message.cardId,
                    )
                )
            }
            is HermesMessage.Prompt -> {
                scope.launch {
                    val approved = approvals.request(
                        id = message.id,
                        title = message.title,
                        text = message.text,
                        toolName = null,
                        ttlSeconds = message.ttlSeconds?.toInt(),
                    )
                    client.replyPrompt(message.id, approved)
                }
            }
            is HermesMessage.PromptClose -> approvals.withdraw(message.id)
            is HermesMessage.Choice -> _currentChoice.value = message
            is HermesMessage.ChoiceClose -> {
                if (_currentChoice.value?.id == message.id) _currentChoice.value = null
            }
            is HermesMessage.Action -> {
                scope.launch { runAction(message) }
            }
            is HermesMessage.Stream -> onStream(message)
            is HermesMessage.Face -> {
                // A bare face message resets the stage to the mascot;
                // bits payloads do not arrive from this gateway.
                if (message.bits == null) stage.setFace(null, message.profile)
            }
            is HermesMessage.Error -> {
                activity.log("error", "${message.code}: ${message.message}")
                _notices.tryEmit(message.message)
            }
            else -> Unit
        }
    }

    private fun onStream(message: HermesMessage.Stream) {
        when (message.raw.optString("type")) {
            "audio.start" -> {
                audioSinks[message.stream] = ByteSink(message)
                message.turn?.let { audioTurns += it }
                stage.setPose(StagePose.SPEAKING)
            }
            "audio.end", "audio.abort" -> {
                val sink = audioSinks.remove(message.stream) ?: return
                // Same 100 ms grace window as the Dart build.
                scope.launch {
                    delay(100)
                    val pcm = sink.buffer.toByteArray()
                    if (pcm.isNotEmpty()) {
                        spokenPlayer.playWav(wavBytesForPcm(pcm, sink.meta.rate ?: 24000))
                    }
                }
            }
            "face.start" -> faceSinks[message.stream] = ByteSink(message)
            "face.end" -> {
                val sink = faceSinks.remove(message.stream) ?: return
                scope.launch {
                    delay(100)
                    val width = sink.meta.width ?: 0
                    val height = sink.meta.height ?: 0
                    val needed = width * height * 2
                    val bytes = sink.buffer.toByteArray()
                    if (width > 0 && height > 0 && bytes.size >= needed) {
                        val png = rgb565ToPng(bytes.copyOf(needed), width, height)
                        if (png != null) {
                            stage.setFace(png, sink.meta.profile)
                            val profile = sink.meta.profile
                            val hash = sink.meta.hash
                            if (profile != null && hash != null) {
                                client.recordThumbHash(profile, hash)
                            }
                        }
                    }
                }
            }
            "face.thumb.start" -> thumbSinks[message.stream] = ByteSink(message)
            "face.thumb.end" -> {
                val sink = thumbSinks.remove(message.stream) ?: return
                val width = sink.meta.width ?: 64
                val height = sink.meta.height ?: 64
                val bytes = sink.buffer.toByteArray()
                val profile = sink.meta.profile
                if (profile != null && bytes.size >= width * height * 2) {
                    val png = rgb565ToPng(bytes.copyOf(width * height * 2), width, height)
                    if (png != null) {
                        _profileThumbs.value = _profileThumbs.value + (profile to png)
                        sink.meta.hash?.let { client.recordThumbHash(profile, it) }
                    }
                }
            }
            "face.thumb" -> {
                // A bare thumb marker clears that profile's thumbnail.
                val profile = message.profile
                if (profile != null) {
                    _profileThumbs.value = _profileThumbs.value - profile
                    client.recordThumbHash(profile, null)
                }
            }
            else -> Unit
        }
    }

    private fun onBinaryFrame(frame: HermesBinaryFrame) {
        when (frame.channel) {
            HermesProtocol.CHANNEL_AUDIO ->
                audioSinks[frame.stream]?.buffer?.write(frame.payload)
            HermesProtocol.CHANNEL_FACE -> {
                faceSinks[frame.stream]?.buffer?.write(frame.payload)
                thumbSinks[frame.stream]?.buffer?.write(frame.payload)
            }
            else -> Unit
        }
    }

    private fun maybeSpeak(text: String) {
        if (!settings.settings.speakReplies) return
        scope.launch { tts.speak(text) }
    }

    // -- actions --------------------------------------------------------------

    /** Runs one gateway `action` message through the executor. */
    suspend fun runAction(action: HermesMessage.Action) {
        if (!::executor.isInitialized) {
            client.sendActionResult(action.id, false, null, "executor not ready")
            return
        }
        var name = action.name
        var args = action.args
        when (name) {
            "buddy.vibrate" -> name = "phone.vibrate"
            "buddy.notify" -> {
                name = "phone.notify"
                args = JSONObject()
                    .put("title", args.optString("title", "Hermes"))
                    .put("text", args.optString("body", ""))
            }
            "buddy.battery" -> name = "device.health"
        }
        commandsRun += 1
        val result = try {
            executor.run(name, args, null)
        } catch (e: Exception) {
            CommandExecutor.Result(false, null, e.message ?: "command failed")
        }
        resultsSent += 1
        lastCommandResult = "${action.name}:${if (result.ok) "ok" else "error"}"
        activity.log("command", lastCommandResult)
        var wire: JSONObject? = result.payload
        if (action.name == "buddy.battery" && wire != null && wire.has("battery_level")) {
            wire = JSONObject(wire.toString())
                .put("battery_pct", wire.optInt("battery_level"))
        }
        client.sendActionResult(
            action.id,
            ok = result.ok,
            result = wire,
            error = if (result.ok) null else (result.error ?: "command failed"),
        )
    }

    private fun screenWidth(): Int = context.resources.displayMetrics.widthPixels
    private fun screenHeight(): Int = context.resources.displayMetrics.heightPixels

    companion object {
        /** Device capabilities advertised in hello (verbatim from service.dart). */
        fun defaultCaps(): JSONObject = JSONObject()
            .put("mic", JSONObject().put("rate", 16000).put("format", "pcm16"))
            .put(
                "speaker",
                JSONObject()
                    .put("rate", 24000)
                    .put("format", "pcm16")
                    .put("formats", JSONArray().put("pcm16"))
                    .put("buffer_ms", 4000),
            )
            .put("inputs", JSONArray().put("talk").put("cancel"))
            .put("talk_mode", "hold")
            .put("display", JSONObject().put("charset", "unicode"))
            .put("card", JSONObject().put("v", 1).put("items", 12).put("qr", 512))
            .put(
                "choice",
                JSONObject().put("v", 1).put("options", 4)
                    .put("title_cols", 64).put("title_lines", 4),
            )
            .put(
                "faces",
                JSONObject().put("v", 2).put("px", 192)
                    .put("frames", false).put("thumbs", 64),
            )
            .put("profiles", true)

        /** The first message the companion sends after pairing. */
        const val INTRO_MESSAGE: String =
            "Initialize Hermes Companion as my companion display and phone. " +
            "Redraw your own Hermes avatar and send it with " +
            "display.draw_url: a full-color PNG, JPEG, WebP or GIF, as sharp as " +
            "you can make it. The phone fits that picture inside a fixed round " +
            "stage. It blinks, looks around, " +
            "and moves through idle, listening, thinking, speaking, boot, and " +
            "shutdown, the way a full-UI Hermes board does. A short tap pets the " +
            "portrait. Holding it sends you a voice note, and the bezel fills for " +
            "that hold. Do not send the " +
            "default gadget character. A GLB URL still displays, but the pixel " +
            "portrait is the one to send. " +
            "Keep the character visible and set the caption with companion.set_status " +
            "to your current activity. Use short plain text with Unicode and emoji " +
            "where they help. You can see through the phone camera with vision.capture, listen " +
            "with voice.listen, and use the phone.* commands registered on this " +
            "device (open links, launch apps, notifications, messages, contacts, " +
            "calendar, location, alarms, timers, clipboard, flashlight, volume, " +
            "ringer, brightness, rotation, vibration, and spoken replies). " +
            "A USB drive plugged in over OTG shows up in usb.list_volumes; " +
            "browse it with usb.list_files and read files with usb.read_file. " +
            "USB serial devices (dev boards, routers, 3D printers, radios, ...) " +
            "show up in usb.serial_list; open one with usb.serial_open and talk " +
            "to it with usb.serial_write_line and usb.serial_read_lines. " +
            "Once Screen control is on, phone.screenshot shows you the screen, " +
            "phone.ui reads it, and phone.tap, phone.swipe, phone.type, and " +
            "phone.press use it. " +
            "Wi-Fi, Bluetooth, NFC, and airplane mode open the system panel. " +
            "Each reply you write is shown as the caption under the " +
            "character, the way a Hermes screen does, and spoken when the phone is " +
            "set to. If already set up, refresh the character and current status. " +
            "Tell me if a command fails."
    }
}

/** Status text -> stage pose (port of poseForStatus in captions.dart). */
fun poseForStatus(text: String): StagePose? {
    val t = text.lowercase()
    return when {
        "listen" in t -> StagePose.LISTENING
        "think" in t || "working" in t || "processing" in t -> StagePose.THINKING
        "speak" in t || "saying" in t -> StagePose.SPEAKING
        "boot" in t || "start" in t -> StagePose.BOOT
        "shut" in t || "sleep" in t -> StagePose.SHUTDOWN
        "idle" in t || "ready" in t -> StagePose.IDLE
        else -> null
    }
}
