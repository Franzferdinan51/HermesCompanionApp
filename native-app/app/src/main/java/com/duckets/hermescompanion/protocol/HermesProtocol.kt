package com.duckets.hermescompanion.protocol

import android.util.Base64
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Hermes Gadget Protocol v1 — constants, device identity and auth crypto.
 * Direct port of hermes_protocol.dart (which mirrors the gateway's
 * protocol.py and the Kotlin DesktopBuddy Crypto.kt):
 *
 *   device -> hello  {proto:1, device_id, name, board, firmware, caps,
 *                     actions, sensors}
 *   server -> challenge {nonce, enrolled}
 *   device -> auth   {key: <b64 device key>}   (first contact / enrollment)
 *          or auth   {mac: <b64 HMAC>}         (known device)
 *   server -> welcome {session, paired, heartbeat_s, ...}
 *
 * device_id = "hg-" + hex(sha256(key))[0:16]
 * mac       = base64(HMAC-SHA256(key, "hermes-gadget/v1|" + device_id
 *                                        + "|" + nonce))
 */
object HermesProtocol {
    const val VERSION = 1
    const val SUBPROTOCOL = "hermes-gadget.v1"
    const val DEFAULT_HOST = "100.68.208.113"
    const val DEFAULT_PORT = 8765
    const val PATH = "/gadget"
    const val KEY_BYTES = 32

    const val CHANNEL_AUDIO = 0x01
    const val CHANNEL_IMAGE = 0x02
    const val CHANNEL_FIRMWARE = 0x03
    const val CHANNEL_FACE = 0x04

    fun generateDeviceKey(): ByteArray {
        val key = ByteArray(KEY_BYTES)
        SecureRandom().nextBytes(key)
        return key
    }

    /** "hg-" + first 16 hex chars of SHA-256(key); null for wrong length. */
    fun deviceIdForKey(key: ByteArray): String? {
        if (key.size != KEY_BYTES) return null
        val digest = MessageDigest.getInstance("SHA-256").digest(key)
        val hex = digest.joinToString("") { "%02x".format(it) }
        return "hg-" + hex.substring(0, 16)
    }

    /** base64(HMAC-SHA256(key, "hermes-gadget/v1|<device_id>|<nonce>")). */
    fun authMacForChallenge(key: ByteArray, deviceId: String, nonce: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        val out = mac.doFinal("hermes-gadget/v1|$deviceId|$nonce".toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(out, Base64.NO_WRAP)
    }
}

/**
 * One binary frame: 4-byte header (u8 channel, u8 stream, u16 LE seq)
 * + payload. Mirrors protocol.BinaryFrame.
 */
class HermesBinaryFrame(
    val channel: Int,
    val stream: Int,
    val seq: Int,
    val payload: ByteArray,
) {
    fun encode(): ByteArray {
        val out = ByteArray(4 + payload.size)
        out[0] = (channel and 0xFF).toByte()
        out[1] = (stream and 0xFF).toByte()
        out[2] = (seq and 0xFF).toByte()
        out[3] = ((seq shr 8) and 0xFF).toByte()
        payload.copyInto(out, 4)
        return out
    }

    companion object {
        fun decode(data: ByteArray): HermesBinaryFrame? {
            if (data.size < 4) return null
            return HermesBinaryFrame(
                channel = data[0].toInt() and 0xFF,
                stream = data[1].toInt() and 0xFF,
                seq = (data[2].toInt() and 0xFF) or ((data[3].toInt() and 0xFF) shl 8),
                payload = data.copyOfRange(4, data.size),
            )
        }
    }
}
