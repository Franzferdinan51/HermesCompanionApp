package com.duckets.hermescompanion.protocol

import android.util.Base64

/**
 * Persistence for the Hermes gadget device credential (port of
 * hermes_store.dart). The credential is the device key itself (32 random
 * bytes, base64), generated once and reused on every reconnect: the
 * gateway enrolls it on first contact and afterwards only ever sees
 * HMAC proofs derived from it.
 */
interface HermesCredentialStore {
    fun readDeviceKey(): String?
    fun writeDeviceKey(keyBase64: String)
    fun deleteDeviceKey()
}

/** In-memory store for tests and previews. */
class MemoryHermesCredentialStore : HermesCredentialStore {
    private var key: String? = null
    override fun readDeviceKey(): String? = key
    override fun writeDeviceKey(keyBase64: String) {
        key = keyBase64
    }

    override fun deleteDeviceKey() {
        key = null
    }
}

/** A resolved device identity: the key bytes plus everything derived. */
class HermesDeviceIdentity(val key: ByteArray, val deviceId: String) {
    val keyBase64: String get() = Base64.encodeToString(key, Base64.NO_WRAP)
}

/**
 * Loads the persisted identity, generating + persisting a fresh key on
 * first use. A stored value that does not decode to a valid 32-byte key
 * is replaced (it could never authenticate anyway).
 */
fun loadOrCreateIdentity(store: HermesCredentialStore): HermesDeviceIdentity {
    val stored = store.readDeviceKey()
    if (stored != null) {
        try {
            val key = Base64.decode(stored, Base64.DEFAULT)
            val id = HermesProtocol.deviceIdForKey(key)
            if (id != null) return HermesDeviceIdentity(key, id)
        } catch (_: IllegalArgumentException) {
            // Fall through and replace the unusable value.
        }
    }
    val key = HermesProtocol.generateDeviceKey()
    val identity = HermesDeviceIdentity(key, HermesProtocol.deviceIdForKey(key)!!)
    store.writeDeviceKey(identity.keyBase64)
    return identity
}
