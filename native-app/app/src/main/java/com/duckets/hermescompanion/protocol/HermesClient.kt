package com.duckets.hermescompanion.protocol

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/** Connection lifecycle states (port of hermes_client.dart). */
enum class HermesConnectionState { DISCONNECTED, CONNECTING, HANDSHAKING, PAIRING, CONNECTED }

/** The chat-shaped subset of gateway messages. */
sealed class HermesChatEvent {
    class TurnStarted(val turn: String) : HermesChatEvent()
    class Transcript(val text: String) : HermesChatEvent()
    class StatusUpdate(val text: String) : HermesChatEvent()
    class ReplyDelta(val turn: String, val text: String) : HermesChatEvent()
    class Reply(val turn: String, val text: String, val interim: Boolean) : HermesChatEvent()
    class TurnEnded(val turn: String, val outcome: String) : HermesChatEvent()
    class Notice(val text: String) : HermesChatEvent()
}

/**
 * Pure protocol + transport client for the Hermes Gadget Protocol v1 —
 * a direct port of HermesGadgetClient (hermes_client.dart):
 * connect -> hello -> challenge -> auth (key at enrollment, HMAC after)
 * -> welcome -> (pairing | connected), client ping at heartbeat/2, drop
 * the socket when inbound traffic is silent for 3x the heartbeat, and
 * reconnect with exponential backoff (1s doubling to a 60s cap, reset
 * after a clean session).
 */
class HermesGadgetClient(
    private val scope: CoroutineScope,
    private val store: HermesCredentialStore,
    var deviceName: String = "Hermes Companion",
    var host: String = HermesProtocol.DEFAULT_HOST,
    var port: Int = HermesProtocol.DEFAULT_PORT,
    var board: String = "android",
    var firmware: String = "0.1.0",
    /** Capabilities advertised in hello; supplied by the service layer. */
    var capsProvider: () -> JSONObject = { JSONObject() },
    var actionsProvider: () -> JSONArray = { JSONArray() },
    var sensorsProvider: () -> JSONObject = { JSONObject() },
    var profile: String? = null,
    var accessToken: String? = null,
    private val initialBackoffMs: Long = 1_000,
    private val maxBackoffMs: Long = 60_000,
) {
    private val http = OkHttpClient.Builder()
        .pingInterval(0, TimeUnit.MILLISECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private val _states = MutableStateFlow(HermesConnectionState.DISCONNECTED)
    val states: StateFlow<HermesConnectionState> = _states
    private val _messages = MutableSharedFlow<HermesMessage>(extraBufferCapacity = 256)
    val messages: SharedFlow<HermesMessage> = _messages
    private val _chatEvents = MutableSharedFlow<HermesChatEvent>(extraBufferCapacity = 256)
    val chatEvents: SharedFlow<HermesChatEvent> = _chatEvents
    private val _pairing = MutableStateFlow<HermesMessage.Pairing?>(null)
    val pairing: StateFlow<HermesMessage.Pairing?> = _pairing
    private val _binaryFrames = MutableSharedFlow<HermesBinaryFrame>(extraBufferCapacity = 256)
    val binaryFrames: SharedFlow<HermesBinaryFrame> = _binaryFrames
    private val _profileRoster = MutableStateFlow<List<HermesProfileEntry>>(emptyList())
    val profileRosterFlow: StateFlow<List<HermesProfileEntry>> = _profileRoster
    private val _profileUpdates = MutableSharedFlow<HermesMessage.Profile>(extraBufferCapacity = 32)
    val profileUpdates: SharedFlow<HermesMessage.Profile> = _profileUpdates

    var currentProfile: String? = null
        private set
    val profileRoster: List<HermesProfileEntry> get() = _profileRoster.value
    private val thumbHashes = mutableMapOf<String, String>()

    val state: HermesConnectionState get() = _states.value
    var sessionId: String? = null
        private set
    var paired: Boolean = false
        private set
    val deviceId: String? get() = identity?.deviceId
    val currentPairing: HermesMessage.Pairing? get() = _pairing.value

    private var identity: HermesDeviceIdentity? = null
    private var socket: WebSocket? = null
    private var loopJob: Job? = null
    private var heartbeatJob: Job? = null
    @Volatile private var wantStop = true
    private var msgSeq = 0
    private var streamSeq = 0
    private val audioSeq = mutableMapOf<Int, Int>()
    private var heartbeatSeconds = 20
    @Volatile private var lastInboundMs = 0L

    fun recordThumbHash(profile: String, hash: String?) {
        if (hash == null) thumbHashes.remove(profile) else thumbHashes[profile] = hash
    }

    fun thumbHashesSnapshot(): Map<String, String> = thumbHashes.toMap()

    /** Starts the connect/reconnect loop. Idempotent. */
    fun start() {
        if (loopJob?.isActive == true) return
        wantStop = false
        if (identity == null) identity = loadOrCreateIdentity(store)
        loopJob = scope.launch { connectLoop() }
    }

    /** Stops the loop and closes the socket; no reconnect follows. */
    fun stop() {
        wantStop = true
        heartbeatJob?.cancel()
        closeSocket()
        setState(HermesConnectionState.DISCONNECTED)
        loopJob?.cancel()
        loopJob = null
    }

    /** Drops the current socket; the loop reconnects immediately. */
    fun reconnectNow() = closeSocket()

    private suspend fun connectLoop() {
        var backoff = initialBackoffMs
        while (!wantStop) {
            var cleanSession = false
            try {
                setState(HermesConnectionState.CONNECTING)
                cleanSession = runSession()
            } catch (_: Exception) {
                cleanSession = false
            }
            if (wantStop) break
            if (cleanSession) backoff = initialBackoffMs
            setState(HermesConnectionState.DISCONNECTED)
            delay(backoff)
            if (backoff < maxBackoffMs) backoff = minOf(backoff * 2, maxBackoffMs)
        }
    }

    /** One connection: handshake, then read until the socket dies. */
    private suspend fun runSession(): Boolean {
        val id = identity ?: return false
        val url = "ws://$host:$port${HermesProtocol.PATH}"
        val request = Request.Builder()
            .url(url)
            .header("Sec-WebSocket-Protocol", HermesProtocol.SUBPROTOCOL)
            .build()
        var welcomed = false
        val done = kotlinx.coroutines.CompletableDeferred<Unit>()
        lastInboundMs = System.currentTimeMillis()

        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                setState(HermesConnectionState.HANDSHAKING)
                sendJson(
                    buildHello(
                        deviceId = id.deviceId,
                        name = deviceName,
                        board = board,
                        firmware = firmware,
                        caps = capsProvider(),
                        actions = actionsProvider(),
                        sensors = sensorsProvider(),
                        profile = currentProfile ?: profile,
                        accessToken = accessToken,
                        thumbs = thumbHashes.toMap(),
                    )
                )
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                lastInboundMs = System.currentTimeMillis()
                handleText(text, id)
                if (sessionId != null) welcomed = true
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                lastInboundMs = System.currentTimeMillis()
                val frame = HermesBinaryFrame.decode(bytes.toByteArray())
                if (frame != null) _binaryFrames.tryEmit(frame)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (!done.isCompleted) done.complete(Unit)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (!done.isCompleted) done.complete(Unit)
            }
        }

        val ws = http.newWebSocket(request, listener)
        socket = ws

        // Heartbeat: ping every heartbeat/2; drop the socket when inbound
        // traffic has been silent for 3x the heartbeat.
        heartbeatJob?.cancel()
        heartbeatJob = scope.launch {
            var lastPing = System.currentTimeMillis()
            while (isActive && socket === ws) {
                delay(250)
                val now = System.currentTimeMillis()
                if (now - lastInboundMs > heartbeatSeconds * 3_000L) {
                    closeSocket()
                    break
                }
                val intervalMs = heartbeatSeconds * 1000L / 2
                if (now - lastPing >= intervalMs) {
                    lastPing = now
                    sendJson(buildPing(now))
                }
            }
        }

        try {
            done.await()
        } finally {
            heartbeatJob?.cancel()
            if (socket === ws) socket = null
            sessionId = null
            try {
                ws.close(1000, null)
            } catch (_: Exception) {
            }
        }
        return welcomed
    }

    private fun closeSocket() {
        val ws = socket
        socket = null
        try {
            ws?.close(1000, null)
        } catch (_: Exception) {
        }
    }

    private fun handleText(frame: String, identity: HermesDeviceIdentity) {
        val message = decodeHermesTextFrame(frame) ?: return
        when (message) {
            is HermesMessage.Challenge -> {
                if (message.enrolled) {
                    sendJson(
                        buildAuthMac(
                            HermesProtocol.authMacForChallenge(
                                identity.key, identity.deviceId, message.nonce
                            )
                        )
                    )
                } else {
                    sendJson(buildAuthKey(identity.keyBase64))
                }
            }
            is HermesMessage.Welcome -> {
                if (message.profile != null) currentProfile = message.profile
                if (message.profiles.isNotEmpty()) {
                    setRoster(parseProfileRoster(JSONArray(message.profiles.map { it.toString() })))
                }
                sessionId = message.session
                heartbeatSeconds = maxOf(5, message.heartbeatSeconds)
                paired = message.paired
                if (message.paired) {
                    _pairing.value = null
                    setState(HermesConnectionState.CONNECTED)
                } else {
                    setState(HermesConnectionState.PAIRING)
                }
                emit(message)
            }
            is HermesMessage.Pairing -> {
                _pairing.value = message
                emit(message)
            }
            is HermesMessage.Paired -> {
                paired = message.paired
                if (message.paired) {
                    _pairing.value = null
                    setState(HermesConnectionState.CONNECTED)
                } else {
                    setState(HermesConnectionState.PAIRING)
                }
                emit(message)
            }
            is HermesMessage.Profiles -> {
                setRoster(parseProfileRoster(JSONArray(message.profiles.map { it.toString() })))
                emit(message)
            }
            is HermesMessage.Profile -> {
                if (message.error == null && message.profile != null) {
                    currentProfile = message.profile
                }
                _profileUpdates.tryEmit(message)
                emit(message)
            }
            is HermesMessage.Ping -> {
                sendJson(buildPong(message.ts))
                emit(message)
            }
            else -> emit(message)
        }
    }

    private fun emit(message: HermesMessage) {
        _messages.tryEmit(message)
        val event: HermesChatEvent? = when (message) {
            is HermesMessage.TurnStart -> HermesChatEvent.TurnStarted(message.turn)
            is HermesMessage.Transcript -> HermesChatEvent.Transcript(message.text)
            is HermesMessage.Status -> HermesChatEvent.StatusUpdate(message.text)
            is HermesMessage.ReplyDelta -> HermesChatEvent.ReplyDelta(message.turn, message.text)
            is HermesMessage.Reply -> HermesChatEvent.Reply(message.turn, message.text, message.interim)
            is HermesMessage.TurnEnd -> HermesChatEvent.TurnEnded(message.turn, message.outcome)
            is HermesMessage.Notice -> HermesChatEvent.Notice(message.text)
            else -> null
        }
        if (event != null) _chatEvents.tryEmit(event)
    }

    private fun setRoster(roster: List<HermesProfileEntry>) {
        _profileRoster.value = roster
        val ids = roster.map { it.id }.toSet()
        thumbHashes.keys.retainAll(ids)
    }

    private fun setState(next: HermesConnectionState) {
        _states.value = next
    }

    private fun sendJson(message: JSONObject) {
        val ws = socket ?: return
        try {
            ws.send(message.toString())
        } catch (_: Exception) {
        }
    }

    /** Sends binary [payload] on [channel]/[stream] with sequence [seq]. */
    fun sendBinaryFrame(channel: Int, stream: Int, seq: Int, payload: ByteArray) {
        val ws = socket ?: return
        val frame = HermesBinaryFrame(channel, stream, seq, payload)
        try {
            ws.send(frame.encode().toByteString())
        } catch (_: Exception) {
        }
    }

    // -- outbound API ---------------------------------------------------------

    fun sendText(text: String, interpret: Boolean = false): String {
        val id = "t${++msgSeq}"
        sendJson(buildText(id, text, interpret))
        return id
    }

    fun cancelTurn() = sendJson(buildCancel())
    fun newSession() = sendJson(buildSessionNew())
    fun replyPrompt(id: String, yes: Boolean) =
        sendJson(buildPromptReply(id, if (yes) "yes" else "no"))

    fun replyChoice(id: String, index: Int) = sendJson(buildChoiceReply(id, index))

    fun sendActionResult(id: String, ok: Boolean, result: JSONObject? = null, error: String? = null) =
        sendJson(buildActionResult(id, ok, result, error))

    fun sendState(snapshot: JSONObject = sensorsProvider()) = sendJson(buildState(snapshot))
    fun selectProfile(profile: String) = sendJson(buildProfileSelect(profile))

    // -- audio uplink ---------------------------------------------------------

    data class Utterance(val id: String, val stream: Int)

    fun beginAudioUtterance(rate: Int = 16000, interpret: Boolean = false): Utterance {
        val id = "a${++msgSeq}"
        val stream = ++streamSeq and 0x3F
        audioSeq[stream] = 0
        sendJson(buildAudioStart(id, stream, rate, interpret = interpret))
        return Utterance(id, stream)
    }

    /** PCM16 chunks framed into <=8 KiB binary audio frames, sequenced. */
    fun sendAudioChunk(stream: Int, pcm: ByteArray) {
        var seq = audioSeq[stream] ?: 0
        var offset = 0
        while (offset < pcm.size) {
            val end = minOf(offset + 8192, pcm.size)
            sendBinaryFrame(
                HermesProtocol.CHANNEL_AUDIO, stream, seq and 0xFFFF,
                pcm.copyOfRange(offset, end),
            )
            seq += 1
            offset = end
        }
        audioSeq[stream] = seq
    }

    fun endAudioUtterance(id: String, stream: Int, durationMs: Int) {
        audioSeq.remove(stream)
        sendJson(buildAudioEnd(id, stream, durationMs))
    }

    fun cancelAudioUtterance(id: String, stream: Int, reason: String = "cancelled") {
        audioSeq.remove(stream)
        sendJson(buildAudioCancel(id, stream, reason))
    }

    /** One-shot utterance: whole recorded PCM16 buffer between start/end. */
    fun sendAudioUtterance(pcm: ByteArray, rate: Int = 16000, interpret: Boolean = false): String {
        val u = beginAudioUtterance(rate, interpret)
        sendAudioChunk(u.stream, pcm)
        val durationMs = (pcm.size * 1000 / (rate * 2))
        endAudioUtterance(u.id, u.stream, durationMs)
        return u.id
    }
}
