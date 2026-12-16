package com.duckets.hermescompanion.data

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray

/** The companion settings model — same fields/defaults as storage.dart. */
data class HermesSettings(
    val theme: String? = null,
    val keepScreenOn: Boolean = false,
    val speakReplies: Boolean = true,
    val allowCalls: Boolean = false,
    val allowSendSms: Boolean = false,
    val speechVolume: Int? = null,
    val speechVoice: String? = null,
    val cameraFacing: String? = null,
    val autoCaptureEnabled: Boolean = false,
    val autoCaptureIntervalMinutes: Int = 60,
    val adbInfoSharingEnabled: Boolean = false,
    val usbStorageEnabled: Boolean = true,
    val usbSerialEnabled: Boolean = true,
    val homeAssistantEnabled: Boolean = false,
    val homeAssistantBaseUrl: String? = null,
    val mqttEnabled: Boolean = false,
    val mqttHost: String? = null,
    val mqttPort: Int? = null,
    val mqttUsername: String? = null,
    val mqttTopicPrefix: String? = null,
    val wakeWordEnabled: Boolean = false,
    val wakeWordModel: String = "hey_jarvis",
    val voiceProvider: String? = null,
    val openRouterModel: String? = null,
    val openRouterVoice: String? = null,
    val localTtsBase: String? = null,
)

/**
 * Plain (non-secret) persistence mirroring the Flutter app's
 * SharedPreferences keys exactly (`hermes_settings_` prefix, gateway
 * host/port, last profile/status, intro flag, always-allowed tools), so
 * the native port reads and writes the same logical settings.
 */
class SettingsStore(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("hermes_companion_prefs", Context.MODE_PRIVATE)

    private val _settings = MutableStateFlow(loadSettings())
    val settingsFlow: StateFlow<HermesSettings> = _settings
    val settings: HermesSettings get() = _settings.value

    private fun key(field: String) = "hermes_settings_$field"

    fun loadSettings(): HermesSettings {
        fun s(f: String): String? = prefs.getString(key(f), null)
        fun b(f: String, d: Boolean): Boolean =
            if (prefs.contains(key(f))) prefs.getBoolean(key(f), d) else d
        fun i(f: String): Int? = if (prefs.contains(key(f))) prefs.getInt(key(f), 0) else null
        return HermesSettings(
            theme = s("theme"),
            keepScreenOn = b("keep_screen_on", false),
            speakReplies = b("speak_replies", true),
            allowCalls = b("allow_calls", false),
            allowSendSms = b("allow_send_sms", false),
            speechVolume = i("speech_volume"),
            speechVoice = s("speech_voice"),
            cameraFacing = s("camera_facing"),
            autoCaptureEnabled = b("auto_capture_enabled", false),
            autoCaptureIntervalMinutes = i("auto_capture_interval_minutes") ?: 60,
            adbInfoSharingEnabled = b("adb_info_sharing_enabled", false),
            usbStorageEnabled = b("usb_storage_enabled", true),
            usbSerialEnabled = b("usb_serial_enabled", true),
            homeAssistantEnabled = b("home_assistant_enabled", false),
            homeAssistantBaseUrl = s("home_assistant_base_url"),
            mqttEnabled = b("mqtt_enabled", false),
            mqttHost = s("mqtt_host"),
            mqttPort = i("mqtt_port"),
            mqttUsername = s("mqtt_username"),
            mqttTopicPrefix = s("mqtt_topic_prefix"),
            wakeWordEnabled = b("wake_word_enabled", false),
            wakeWordModel = s("wake_word_model") ?: "hey_jarvis",
            voiceProvider = s("voice_provider"),
            openRouterModel = s("openrouter_model"),
            openRouterVoice = s("openrouter_voice"),
            localTtsBase = s("local_tts_base"),
        )
    }

    fun saveSettings(next: HermesSettings) {
        val e = prefs.edit()
        fun s(f: String, v: String?) {
            if (v == null) e.remove(key(f)) else e.putString(key(f), v)
        }
        fun b(f: String, v: Boolean) = e.putBoolean(key(f), v)
        fun i(f: String, v: Int?) {
            if (v == null) e.remove(key(f)) else e.putInt(key(f), v)
        }
        s("theme", next.theme); b("keep_screen_on", next.keepScreenOn)
        b("speak_replies", next.speakReplies); b("allow_calls", next.allowCalls)
        b("allow_send_sms", next.allowSendSms); i("speech_volume", next.speechVolume)
        s("speech_voice", next.speechVoice); s("camera_facing", next.cameraFacing)
        b("auto_capture_enabled", next.autoCaptureEnabled)
        i("auto_capture_interval_minutes", next.autoCaptureIntervalMinutes)
        b("adb_info_sharing_enabled", next.adbInfoSharingEnabled)
        b("usb_storage_enabled", next.usbStorageEnabled)
        b("usb_serial_enabled", next.usbSerialEnabled)
        b("home_assistant_enabled", next.homeAssistantEnabled)
        s("home_assistant_base_url", next.homeAssistantBaseUrl)
        b("mqtt_enabled", next.mqttEnabled); s("mqtt_host", next.mqttHost)
        i("mqtt_port", next.mqttPort); s("mqtt_username", next.mqttUsername)
        s("mqtt_topic_prefix", next.mqttTopicPrefix)
        b("wake_word_enabled", next.wakeWordEnabled); s("wake_word_model", next.wakeWordModel)
        s("voice_provider", next.voiceProvider); s("openrouter_model", next.openRouterModel)
        s("openrouter_voice", next.openRouterVoice); s("local_tts_base", next.localTtsBase)
        e.apply()
        _settings.value = next
    }

    fun updateSettings(transform: (HermesSettings) -> HermesSettings) =
        saveSettings(transform(settings))

    // -- gateway + profile + status + intro (storage.dart) -------------------

    fun loadGatewayHost(): String? = prefs.getString("hermes_gateway_host", null)
    fun loadGatewayPort(): Int? =
        if (prefs.contains("hermes_gateway_port")) prefs.getInt("hermes_gateway_port", 8765) else null

    fun saveGateway(host: String, port: Int) {
        prefs.edit().putString("hermes_gateway_host", host)
            .putInt("hermes_gateway_port", port).apply()
    }

    fun loadLastProfile(): String? = prefs.getString("hermes_last_profile", null)
    fun saveLastProfile(profile: String) {
        prefs.edit().putString("hermes_last_profile", profile).apply()
    }

    fun loadStatus(): String = prefs.getString("hermes_last_status", null) ?: ""
    fun saveStatus(text: String) {
        prefs.edit().putString("hermes_last_status", text).apply()
    }

    fun loadIntroSent(): Boolean = prefs.getBoolean("hermes_intro_sent", false)
    fun saveIntroSent(sent: Boolean) {
        prefs.edit().putBoolean("hermes_intro_sent", sent).apply()
    }

    // -- approvals: persistent "always allow" tool set ------------------------

    fun loadAlwaysAllowed(): Set<String> {
        val raw = prefs.getString("hermes_always_allowed_tools", null) ?: return emptySet()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { arr.optString(it) }.filter { it.isNotEmpty() }.toSet()
        } catch (_: Exception) {
            emptySet()
        }
    }

    fun setAlwaysAllowed(tool: String, allowed: Boolean) {
        val current = loadAlwaysAllowed().toMutableSet()
        if (allowed) current.add(tool) else current.remove(tool)
        val arr = JSONArray()
        current.forEach { arr.put(it) }
        prefs.edit().putString("hermes_always_allowed_tools", arr.toString()).apply()
    }

    /** Raw prefs access for the chat store (chat_history_v1 / chat_meta_v1). */
    fun rawPrefs(): SharedPreferences = prefs
}
