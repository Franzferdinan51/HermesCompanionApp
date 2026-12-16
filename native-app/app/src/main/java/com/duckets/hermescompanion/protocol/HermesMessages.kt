package com.duckets.hermescompanion.protocol

import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

/**
 * Typed message models for the Hermes Gadget Protocol v1.
 * Direct port of hermes_messages.dart: server -> device frames parse into
 * the [HermesMessage] hierarchy (unknown types kept as [Unknown]), and the
 * `build*` functions produce the exact JSON the gateway routes on.
 */
sealed class HermesMessage(val raw: JSONObject) {
    val type: String get() = raw.optString("type", "")

    class Challenge(raw: JSONObject, val nonce: String, val enrolled: Boolean) : HermesMessage(raw)
    class Welcome(
        raw: JSONObject,
        val session: String,
        val paired: Boolean,
        val heartbeatSeconds: Int,
        val profile: String?,
        val profiles: List<JSONObject>,
        val language: String?,
        val faceHash: String?,
    ) : HermesMessage(raw)

    class Pairing(raw: JSONObject, val code: String, val command: String) : HermesMessage(raw)
    class Paired(raw: JSONObject, val paired: Boolean, val reason: String?) : HermesMessage(raw)
    class Ping(raw: JSONObject, val ts: Long) : HermesMessage(raw)
    class TurnStart(raw: JSONObject, val turn: String) : HermesMessage(raw)
    class Transcript(raw: JSONObject, val text: String) : HermesMessage(raw)
    class Status(raw: JSONObject, val text: String) : HermesMessage(raw)
    class ReplyDelta(raw: JSONObject, val turn: String, val text: String) : HermesMessage(raw)
    class Reply(raw: JSONObject, val turn: String, val text: String, val interim: Boolean) :
        HermesMessage(raw)

    class TurnEnd(raw: JSONObject, val turn: String, val outcome: String) : HermesMessage(raw)
    class Notice(raw: JSONObject, val text: String, val ttlSeconds: Double?) : HermesMessage(raw)
    class Prompt(
        raw: JSONObject,
        val id: String,
        val title: String,
        val text: String,
        val ttlSeconds: Double?,
    ) : HermesMessage(raw)

    class PromptClose(raw: JSONObject, val id: String) : HermesMessage(raw)
    class Choice(
        raw: JSONObject,
        val id: String,
        val title: String,
        val options: List<String>,
        val ttlSeconds: Double?,
    ) : HermesMessage(raw)

    class ChoiceClose(raw: JSONObject, val id: String) : HermesMessage(raw)
    class Display(
        raw: JSONObject,
        val title: String?,
        val body: String?,
        val ttlSeconds: Double?,
        val cardId: String?,
        val items: List<String>,
        val progress: Int?,
        val qr: String?,
    ) : HermesMessage(raw)

    class Action(
        raw: JSONObject,
        val id: String,
        val name: String,
        val args: JSONObject,
    ) : HermesMessage(raw)

    class Profiles(raw: JSONObject, val profiles: List<JSONObject>) : HermesMessage(raw)
    class Profile(raw: JSONObject, val profile: String?, val error: String?) : HermesMessage(raw)

    /** audio/image/face stream markers; payload bytes ride binary frames. */
    class Stream(
        raw: JSONObject,
        val stream: Int,
        val rate: Int?,
        val turn: String?,
        val width: Int?,
        val height: Int?,
        val profile: String?,
        val hash: String?,
    ) : HermesMessage(raw)

    class Face(raw: JSONObject, val profile: String?, val hash: String?, val bits: String?) :
        HermesMessage(raw)

    class Error(raw: JSONObject, val code: String, val message: String) : HermesMessage(raw)
    class Unknown(raw: JSONObject) : HermesMessage(raw)
}

data class HermesProfileEntry(val id: String, val name: String)

fun parseProfileRoster(value: Any?): List<HermesProfileEntry> {
    val out = mutableListOf<HermesProfileEntry>()
    val arr = value as? JSONArray ?: return out
    for (i in 0 until arr.length()) {
        val e = arr.optJSONObject(i) ?: continue
        val id = e.optString("id", "")
        if (id.isEmpty()) continue
        val name = e.optString("name", "")
        out += HermesProfileEntry(id, if (name.isNotEmpty()) name else id)
    }
    return out
}

private fun JSONObject.str(key: String): String = optString(key, "")
private fun JSONObject.strOrNull(key: String): String? {
    val v = if (has(key) && !isNull(key)) optString(key) else null
    return if (v.isNullOrEmpty()) null else v
}

private fun JSONObject.intOr(key: String, fallback: Int = 0): Int =
    if (has(key) && !isNull(key)) optInt(key, fallback) else fallback

private fun JSONObject.doubleOrNull(key: String): Double? =
    if (has(key) && !isNull(key)) optDouble(key, Double.NaN).takeIf { !it.isNaN() } else null

private fun JSONObject.mapList(key: String): List<JSONObject> {
    val arr = optJSONArray(key) ?: return emptyList()
    return (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }
}

private fun JSONObject.stringList(key: String): List<String> {
    val arr = optJSONArray(key) ?: return emptyList()
    return (0 until arr.length()).mapNotNull { arr.optString(it).takeIf { s -> s.isNotEmpty() || true } }
        .filter { it.isNotEmpty() || arr.length() == 0 }
}

/** Parses one decoded JSON frame; unknown types are kept, never dropped. */
fun parseHermesMessage(raw: JSONObject): HermesMessage = when (raw.optString("type")) {
    "challenge" -> HermesMessage.Challenge(
        raw, raw.str("nonce"), raw.optBoolean("enrolled", false)
    )
    "welcome" -> HermesMessage.Welcome(
        raw,
        session = raw.str("session"),
        paired = raw.optBoolean("paired", false),
        heartbeatSeconds = raw.intOr("heartbeat_s", 20),
        profile = raw.strOrNull("profile"),
        profiles = raw.mapList("profiles"),
        language = raw.strOrNull("language"),
        faceHash = raw.strOrNull("face"),
    )
    "pairing" -> HermesMessage.Pairing(raw, raw.str("code"), raw.str("command"))
    "paired" -> HermesMessage.Paired(raw, true, null)
    "unpaired" -> HermesMessage.Paired(raw, false, raw.strOrNull("reason"))
    "ping" -> HermesMessage.Ping(raw, raw.optLong("ts", 0))
    "turn.start" -> HermesMessage.TurnStart(raw, raw.str("turn"))
    "transcript" -> HermesMessage.Transcript(raw, raw.str("text"))
    "status" -> HermesMessage.Status(raw, raw.str("text"))
    "reply.delta" -> HermesMessage.ReplyDelta(raw, raw.str("turn"), raw.str("text"))
    "reply" -> HermesMessage.Reply(
        raw, raw.str("turn"), raw.str("text"), raw.optBoolean("interim", false)
    )
    "turn.end" -> HermesMessage.TurnEnd(raw, raw.str("turn"), raw.str("outcome"))
    "notice" -> HermesMessage.Notice(raw, raw.str("text"), raw.doubleOrNull("ttl_s"))
    "prompt" -> HermesMessage.Prompt(
        raw, raw.str("id"), raw.str("title"), raw.str("text"), raw.doubleOrNull("ttl_s")
    )
    "prompt.close" -> HermesMessage.PromptClose(raw, raw.str("id"))
    "choice" -> HermesMessage.Choice(
        raw, raw.str("id"), raw.str("title"), raw.stringList("options"), raw.doubleOrNull("ttl_s")
    )
    "choice.close" -> HermesMessage.ChoiceClose(raw, raw.str("id"))
    "display" -> HermesMessage.Display(
        raw,
        title = raw.strOrNull("title"),
        body = raw.strOrNull("body"),
        ttlSeconds = raw.doubleOrNull("ttl_s"),
        cardId = raw.strOrNull("id"),
        items = raw.stringList("items"),
        progress = if (raw.has("progress") && !raw.isNull("progress")) raw.optInt("progress") else null,
        qr = raw.strOrNull("qr"),
    )
    "action" -> HermesMessage.Action(
        raw, raw.str("id"), raw.str("name"),
        raw.optJSONObject("args") ?: JSONObject(),
    )
    "profiles" -> HermesMessage.Profiles(raw, raw.mapList("profiles"))
    "profile" -> HermesMessage.Profile(raw, raw.strOrNull("profile"), raw.strOrNull("error"))
    "audio.start", "audio.end", "audio.abort",
    "image.start", "image.end",
    "face.start", "face.thumb", "face.thumb.start", "face.thumb.end", "face.end",
    -> HermesMessage.Stream(
        raw,
        stream = raw.intOr("stream"),
        rate = if (raw.has("rate") && !raw.isNull("rate")) raw.optInt("rate") else null,
        turn = raw.strOrNull("turn"),
        width = if (raw.has("width") && !raw.isNull("width")) raw.optInt("width") else null,
        height = if (raw.has("height") && !raw.isNull("height")) raw.optInt("height") else null,
        profile = raw.strOrNull("profile"),
        hash = raw.strOrNull("hash"),
    )
    "face" -> HermesMessage.Face(
        raw, raw.strOrNull("profile"), raw.strOrNull("hash"),
        if (raw.has("bits") && !raw.isNull("bits")) raw.optString("bits") else null,
    )
    "error" -> HermesMessage.Error(raw, raw.str("code"), raw.str("message"))
    else -> HermesMessage.Unknown(raw)
}

/** Decodes a raw text frame; null when not a JSON object. */
fun decodeHermesTextFrame(frame: String): HermesMessage? = try {
    val decoded = JSONObject(frame)
    parseHermesMessage(decoded)
} catch (_: Exception) {
    null
}

// ---------------------------------------------------------------------------
// Device -> server frame builders (gateway routes on `type`).
// ---------------------------------------------------------------------------

fun buildHello(
    deviceId: String,
    name: String,
    board: String = "android",
    firmware: String,
    caps: JSONObject = JSONObject(),
    actions: JSONArray = JSONArray(),
    sensors: JSONObject = JSONObject(),
    profile: String? = null,
    accessToken: String? = null,
    thumbs: Map<String, String> = emptyMap(),
    faceHash: String? = null,
): JSONObject = JSONObject().apply {
    put("type", "hello")
    put("proto", HermesProtocol.VERSION)
    put("device_id", deviceId)
    put("name", name)
    put("board", board)
    put("firmware", firmware)
    put("caps", caps)
    put("actions", actions)
    put("sensors", sensors)
    if (profile != null) put("profile", profile)
    if (accessToken != null) put("token", accessToken)
    if (thumbs.isNotEmpty()) {
        val t = JSONObject()
        thumbs.forEach { (k, v) -> t.put(k, v) }
        put("thumbs", t)
    }
    if (faceHash != null) put("face", faceHash)
}

fun buildAuthKey(keyBase64: String): JSONObject =
    JSONObject().put("type", "auth").put("key", keyBase64)

fun buildAuthMac(macBase64: String): JSONObject =
    JSONObject().put("type", "auth").put("mac", macBase64)

fun buildText(id: String, text: String, interpret: Boolean = false): JSONObject =
    JSONObject().apply {
        put("type", "text")
        put("id", id)
        put("text", text)
        if (interpret) put("interpret", true)
    }

fun buildPong(ts: Long): JSONObject = JSONObject().put("type", "pong").put("ts", ts)
fun buildPing(ts: Long): JSONObject = JSONObject().put("type", "ping").put("ts", ts)
fun buildCancel(): JSONObject = JSONObject().put("type", "cancel")
fun buildSessionNew(): JSONObject = JSONObject().put("type", "session.new")

fun buildAudioStart(
    id: String,
    stream: Int,
    rate: Int,
    mode: String = "hold",
    interpret: Boolean = false,
): JSONObject = JSONObject().apply {
    put("type", "audio.start")
    put("id", id)
    put("stream", stream)
    put("rate", rate)
    put("format", "pcm16")
    put("mode", mode)
    if (interpret) put("interpret", true)
}

fun buildAudioEnd(id: String, stream: Int, durationMs: Int): JSONObject = JSONObject().apply {
    put("type", "audio.end")
    put("id", id)
    put("stream", stream)
    put("duration_ms", durationMs)
}

fun buildAudioCancel(id: String, stream: Int, reason: String): JSONObject = JSONObject().apply {
    put("type", "audio.cancel")
    put("id", id)
    put("stream", stream)
    put("reason", reason)
}

fun buildPromptReply(id: String, answer: String): JSONObject = JSONObject().apply {
    put("type", "prompt.reply")
    put("id", id)
    put("answer", answer)
}

fun buildChoiceReply(id: String, index: Int): JSONObject = JSONObject().apply {
    put("type", "choice.reply")
    put("id", id)
    put("index", index)
}

fun buildActionResult(
    id: String,
    ok: Boolean,
    result: JSONObject? = null,
    error: String? = null,
): JSONObject = JSONObject().apply {
    put("type", "action.result")
    put("id", id)
    put("ok", ok)
    if (result != null) put("result", result)
    if (error != null) put("error", error)
}

fun buildState(sensors: JSONObject): JSONObject =
    JSONObject().put("type", "state").put("sensors", sensors)

fun buildProfileSelect(profile: String): JSONObject =
    JSONObject().put("type", "profile.select").put("profile", profile)

/** base64 of raw bytes, NO_WRAP (matches Dart base64Encode). */
fun b64(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)
