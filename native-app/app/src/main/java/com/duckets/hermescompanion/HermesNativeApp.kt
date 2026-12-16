package com.duckets.hermescompanion

import android.app.Application
import com.duckets.hermescompanion.data.ActivityLog
import com.duckets.hermescompanion.data.CanvasStore
import com.duckets.hermescompanion.data.CardStore
import com.duckets.hermescompanion.data.ChatStore
import com.duckets.hermescompanion.data.CompanionHealth
import com.duckets.hermescompanion.data.InteractiveCardStore
import com.duckets.hermescompanion.data.MediaQueueStore
import com.duckets.hermescompanion.data.SceneStore
import com.duckets.hermescompanion.data.SecureStore
import com.duckets.hermescompanion.data.SensorReader
import com.duckets.hermescompanion.data.SettingsStore
import com.duckets.hermescompanion.data.StageStore
import com.duckets.hermescompanion.data.VisionAnalyzer
import com.duckets.hermescompanion.data.WorkspaceFiles
import com.duckets.hermescompanion.executor.CommandExecutor
import com.duckets.hermescompanion.phone.PhoneBridge
import com.duckets.hermescompanion.service.ApprovalManager
import com.duckets.hermescompanion.service.GadgetService
import com.duckets.hermescompanion.voice.SpokenPlayer
import com.duckets.hermescompanion.voice.TtsRouter
import com.duckets.hermescompanion.voice.VoiceRecorder
import com.duckets.hermescompanion.voice.WakeWordService
import kotlinx.coroutines.launch
import java.io.File

/**
 * Application object: builds the object graph once (stores, bridge,
 * executor, gadget service) so the foreground service and the UI share
 * one link, one chat history, and one stage.
 */
class HermesNativeApp : Application() {

    lateinit var settings: SettingsStore
        private set
    lateinit var secure: SecureStore
        private set
    lateinit var chat: ChatStore
        private set
    lateinit var stage: StageStore
        private set
    lateinit var displayCards: CardStore
        private set
    lateinit var interactiveCards: InteractiveCardStore
        private set
    lateinit var activity: ActivityLog
        private set
    lateinit var files: WorkspaceFiles
        private set
    lateinit var scenes: SceneStore
        private set
    lateinit var canvas: CanvasStore
        private set
    lateinit var mediaQueue: MediaQueueStore
        private set
    lateinit var bridge: PhoneBridge
        private set
    lateinit var approvals: ApprovalManager
        private set
    lateinit var spokenPlayer: SpokenPlayer
        private set
    lateinit var tts: TtsRouter
        private set
    lateinit var recorder: VoiceRecorder
        private set
    lateinit var service: GadgetService
        private set
    lateinit var wakeWord: WakeWordService
        private set
    lateinit var liveMode: com.duckets.hermescompanion.voice.LiveMode
        private set

    @Volatile
    var appInForeground: Boolean = false

    @Volatile
    var graphReady: Boolean = false
        private set

    override fun onCreate() {
        super.onCreate()
        instance = this
        settings = SettingsStore(this)
        secure = SecureStore(this)
        chat = ChatStore(settings, filesDir)
        stage = StageStore(filesDir, settings)
        displayCards = CardStore()
        interactiveCards = InteractiveCardStore()
        activity = ActivityLog()
        files = WorkspaceFiles(filesDir)
        scenes = SceneStore(filesDir)
        canvas = CanvasStore(filesDir)
        mediaQueue = MediaQueueStore()
        approvals = ApprovalManager(settings)
        spokenPlayer = SpokenPlayer(this)
    }

    /**
     * Builds the bridge-dependent graph (bridge, TTS, recorder, gadget
     * service, executor, wake word, live mode). The phone bridge needs
     * a real Activity (window focus, display, turn-screen-on), so this
     * runs from MainActivity's onCreate; the foreground service only
     * starts after an attach.
     */
    fun attachActivity(hostActivity: android.app.Activity) {
        if (graphReady) return
        bridge = PhoneBridge(hostActivity)
        tts = TtsRouter(this, bridge, settings, secure, spokenPlayer)
        recorder = VoiceRecorder(bridge)

        service = GadgetService(
            context = this,
            settings = settings,
            secure = secure,
            chat = chat,
            stage = stage,
            displayCards = displayCards,
            interactiveCards = interactiveCards,
            activity = activity,
            approvals = approvals,
            spokenPlayer = spokenPlayer,
            tts = tts,
        )
        val executor = CommandExecutor(
            context = this,
            bridge = bridge,
            settings = settings,
            secure = secure,
            stage = stage,
            displayCards = displayCards,
            interactiveCards = interactiveCards,
            files = files,
            scenes = scenes,
            mediaQueue = mediaQueue,
            sensors = SensorReader(this),
            health = CompanionHealth(this, BuildConfig.VERSION_NAME),
            vision = VisionAnalyzer(files),
            recorder = recorder,
            postToHermes = { message, path, mime, name ->
                service.sendChat(message, path, mime, name)
            },
            saveAttachment = { bytes, name ->
                val dir = chat.attachmentsDir()
                val safe = name.replace(Regex("[^A-Za-z0-9._-]"), "_")
                val file = File(dir, "${System.currentTimeMillis()}-$safe")
                file.writeBytes(bytes)
                file.absolutePath
            },
        )
        service.executor = executor

        liveMode = com.duckets.hermescompanion.voice.LiveMode(
            service = service,
            recorder = recorder,
            stage = stage,
            scope = kotlinx.coroutines.CoroutineScope(
                kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default
            ),
        )
        wakeWord = WakeWordService(this, bridge) {
            // Heard the wake word: open a hands-free live session.
            liveMode.start()
        }
        syncWakeWord()
        startBackgroundLoops()
        graphReady = true
    }

    /**
     * The two periodic background loops of the Flutter build:
     *  - auto-capture: when enabled, photograph on the configured
     *    interval and post it to the Hermes chat;
     *  - MQTT bridge: when MQTT is enabled, publish Home Assistant
     *    discovery once and the phone state every 30 s.
     */
    private fun startBackgroundLoops() {
        val scope = kotlinx.coroutines.CoroutineScope(
            kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default
        )
        scope.launch { autoCaptureLoop() }
        scope.launch { mqttBridgeLoop() }
    }

    private suspend fun autoCaptureLoop() {
        var lastCaptureMs = 0L
        while (true) {
            kotlinx.coroutines.delay(30_000)
            val s = settings.settings
            if (!s.autoCaptureEnabled) continue
            val intervalMs = s.autoCaptureIntervalMinutes.coerceAtLeast(1) * 60_000L
            if (System.currentTimeMillis() - lastCaptureMs < intervalMs) continue
            lastCaptureMs = System.currentTimeMillis()
            try {
                val jpeg = com.duckets.hermescompanion.voice.awaitBridge { r ->
                    bridge.callDirect(
                        "captureJpeg",
                        mapOf("facing" to (s.cameraFacing ?: "back")),
                        r,
                    )
                } as? ByteArray ?: continue
                val dir = chat.attachmentsDir()
                val file = File(dir, "auto-capture-${System.currentTimeMillis()}.jpg")
                file.writeBytes(jpeg)
                val stamp = java.text.SimpleDateFormat(
                    "yyyy-MM-dd HH:mm", java.util.Locale.US
                ).format(java.util.Date())
                service.sendChat(
                    "Auto-capture $stamp (${s.cameraFacing ?: "back"} camera)",
                    file.absolutePath,
                    "image/jpeg",
                    "auto-capture.jpg",
                )
            } catch (_: Exception) {
                // Auto-capture is best-effort; the next interval retries.
            }
        }
    }

    private suspend fun mqttBridgeLoop() {
        val bridgeMqtt = com.duckets.hermescompanion.integrations.MqttBridge()
        var discoverySentFor: String? = null
        while (true) {
            kotlinx.coroutines.delay(30_000)
            val s = settings.settings
            if (!s.mqttEnabled || s.mqttHost.isNullOrEmpty()) continue
            val config = com.duckets.hermescompanion.integrations.HomeConfig(
                mqttEnabled = true,
                mqttHost = s.mqttHost ?: "",
                mqttPort = s.mqttPort ?: 1883,
                mqttUsername = s.mqttUsername ?: "",
                mqttPassword = secure.read(SecureStore.KEY_MQTT_PASSWORD) ?: "",
                mqttTopicPrefix = s.mqttTopicPrefix ?: "hermes_companion",
            )
            try {
                val deviceId = service.client.deviceId ?: "hermes-companion"
                if (discoverySentFor != deviceId) {
                    bridgeMqtt.publishDiscovery(config, deviceId, "Hermes Companion")
                    discoverySentFor = deviceId
                }
                val health = CompanionHealth(this, BuildConfig.VERSION_NAME).health()
                val state = org.json.JSONObject()
                    .put("battery_level", health.opt("battery_level"))
                    .put("charging", health.optBoolean("charging"))
                    .put("last_seen", java.time.Instant.now().toString())
                bridgeMqtt.publishState(config, state)
            } catch (_: Exception) {
                // Broker outages are transient; the next cycle retries.
            }
        }
    }

    /** Reconciles the wake-word engine with the current settings. */
    fun syncWakeWord() {
        val s = settings.settings
        val sensitivity = settings.rawPrefs()
            .getFloat("hermes_wake_word_sensitivity", 0.5f).toDouble()
        wakeWord.sync(s.wakeWordEnabled, sensitivity)
    }

    companion object {
        @Volatile
        lateinit var instance: HermesNativeApp
            private set
    }
}
