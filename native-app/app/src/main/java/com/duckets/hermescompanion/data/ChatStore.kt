package com.duckets.hermescompanion.data

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** One chat message (mirrors chat.dart's ChatMessage surface). */
data class ChatMessage(
    val id: Int,
    val sentAtMs: Long,
    val role: String, // user | assistant | system
    val text: String,
    val streaming: Boolean = false,
    val status: String = "sent", // sending | sent | error
    val serverId: String? = null,
    val attachmentPath: String? = null,
    val attachmentMime: String? = null,
    val attachmentName: String? = null,
    val canvasDocId: String? = null,
    val canvasTitle: String? = null,
    val canvasUpdated: Boolean = false,
    val hasAudio: Boolean = false,
)

/**
 * The conversation: an ordered message list with the same persistence as
 * the Flutter app (`chat_history_v1` JSON in prefs, max 200 stored,
 * `chat_meta_v1` pin/archive flags), plus the outbox for messages typed
 * while offline (flushed on reconnect, like outbox.dart).
 */
class ChatStore(private val settings: SettingsStore, private val filesDir: File) {
    private val _messages = MutableStateFlow<List<ChatMessage>>(emptyList())
    val messages: StateFlow<List<ChatMessage>> = _messages
    private var nextId = 1

    data class ChatMeta(val pinned: Boolean = false, val archived: Boolean = false)

    private val _meta = MutableStateFlow(ChatMeta())
    val meta: StateFlow<ChatMeta> = _meta

    init {
        restore()
        restoreMeta()
    }

    fun addUser(text: String, attachmentPath: String? = null, attachmentMime: String? = null, attachmentName: String? = null): ChatMessage {
        val msg = ChatMessage(
            id = nextId++, sentAtMs = System.currentTimeMillis(), role = "user",
            text = text, status = "sending",
            attachmentPath = attachmentPath, attachmentMime = attachmentMime,
            attachmentName = attachmentName,
        )
        append(msg)
        return msg
    }

    fun addSystem(text: String): ChatMessage {
        val msg = ChatMessage(
            id = nextId++, sentAtMs = System.currentTimeMillis(), role = "system", text = text,
        )
        append(msg)
        return msg
    }

    /** Creates or returns the streaming assistant message for [serverId]. */
    fun beginAssistant(serverId: String?): ChatMessage {
        if (serverId != null) {
            _messages.value.firstOrNull { it.serverId == serverId }?.let { return it }
        }
        val msg = ChatMessage(
            id = nextId++, sentAtMs = System.currentTimeMillis(), role = "assistant",
            text = "", streaming = true, serverId = serverId,
        )
        append(msg)
        return msg
    }

    fun update(id: Int, transform: (ChatMessage) -> ChatMessage) {
        _messages.value = _messages.value.map { if (it.id == id) transform(it) else it }
        save()
    }

    fun appendDelta(serverId: String?, delta: String) {
        val msg = beginAssistant(serverId)
        update(msg.id) { it.copy(text = it.text + delta, streaming = true) }
    }

    fun setFinal(serverId: String?, text: String, hasAudio: Boolean = false) {
        val msg = beginAssistant(serverId)
        update(msg.id) {
            it.copy(text = text, streaming = false, status = "sent", hasAudio = hasAudio || it.hasAudio)
        }
    }

    fun finishTurn(serverId: String?) {
        if (serverId == null) return
        val msg = _messages.value.firstOrNull { it.serverId == serverId } ?: return
        update(msg.id) { it.copy(streaming = false) }
    }

    fun markAllSent() {
        _messages.value = _messages.value.map {
            if (it.status == "sending") it.copy(status = "sent") else it
        }
        save()
    }

    private fun append(msg: ChatMessage) {
        var list = _messages.value + msg
        if (list.size > MAX_IN_MEMORY) list = list.takeLast(MAX_IN_MEMORY)
        _messages.value = list
        save()
    }

    fun clear() {
        _messages.value = emptyList()
        settings.rawPrefs().edit().remove(KEY_HISTORY).apply()
    }

    fun setPinned(pinned: Boolean) {
        _meta.value = _meta.value.copy(pinned = pinned)
        saveMeta()
    }

    fun setArchived(archived: Boolean) {
        _meta.value = _meta.value.copy(archived = archived)
        saveMeta()
    }

    fun search(query: String): List<ChatMessage> {
        val q = query.trim().lowercase()
        if (q.isEmpty()) return _messages.value
        return _messages.value.filter { it.text.lowercase().contains(q) }
    }

    // -- persistence ----------------------------------------------------------

    private fun save() {
        try {
            val arr = JSONArray()
            for (m in _messages.value.takeLast(MAX_STORED)) {
                arr.put(JSONObject().apply {
                    put("id", m.id)
                    put("sentAt", m.sentAtMs)
                    put("role", m.role)
                    put("text", m.text)
                    put("status", m.status)
                    if (m.serverId != null) put("serverId", m.serverId)
                    if (m.attachmentPath != null) put("attachmentPath", m.attachmentPath)
                    if (m.attachmentMime != null) put("attachmentMime", m.attachmentMime)
                    if (m.attachmentName != null) put("attachmentName", m.attachmentName)
                    if (m.canvasDocId != null) put("canvasDocId", m.canvasDocId)
                    if (m.canvasTitle != null) put("canvasTitle", m.canvasTitle)
                    if (m.canvasUpdated) put("canvasUpdated", true)
                    if (m.hasAudio) put("hasAudio", true)
                })
            }
            settings.rawPrefs().edit().putString(KEY_HISTORY, arr.toString()).apply()
        } catch (_: Exception) {
        }
    }

    private fun restore() {
        try {
            val raw = settings.rawPrefs().getString(KEY_HISTORY, null) ?: return
            val arr = JSONArray(raw)
            val list = mutableListOf<ChatMessage>()
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val m = ChatMessage(
                    id = o.optInt("id", i + 1),
                    sentAtMs = o.optLong("sentAt", 0),
                    role = o.optString("role", "assistant"),
                    text = o.optString("text", ""),
                    status = o.optString("status", "sent"),
                    serverId = o.optString("serverId").ifEmpty { null },
                    attachmentPath = o.optString("attachmentPath").ifEmpty { null },
                    attachmentMime = o.optString("attachmentMime").ifEmpty { null },
                    attachmentName = o.optString("attachmentName").ifEmpty { null },
                    canvasDocId = o.optString("canvasDocId").ifEmpty { null },
                    canvasTitle = o.optString("canvasTitle").ifEmpty { null },
                    canvasUpdated = o.optBoolean("canvasUpdated", false),
                    hasAudio = o.optBoolean("hasAudio", false),
                )
                list += m
                if (m.id >= nextId) nextId = m.id + 1
            }
            _messages.value = list
        } catch (_: Exception) {
        }
    }

    private fun saveMeta() {
        try {
            val o = JSONObject()
                .put("pinned", _meta.value.pinned)
                .put("archived", _meta.value.archived)
            settings.rawPrefs().edit().putString(KEY_META, o.toString()).apply()
        } catch (_: Exception) {
        }
    }

    private fun restoreMeta() {
        try {
            val raw = settings.rawPrefs().getString(KEY_META, null) ?: return
            val o = JSONObject(raw)
            _meta.value = ChatMeta(o.optBoolean("pinned"), o.optBoolean("archived"))
        } catch (_: Exception) {
        }
    }

    /** Directory holding chat attachment files (shared images etc.). */
    fun attachmentsDir(): File = File(filesDir, "chat_attachments").apply { mkdirs() }

    companion object {
        private const val KEY_HISTORY = "chat_history_v1"
        private const val KEY_META = "chat_meta_v1"
        private const val MAX_STORED = 200
        private const val MAX_IN_MEMORY = 400
    }
}
