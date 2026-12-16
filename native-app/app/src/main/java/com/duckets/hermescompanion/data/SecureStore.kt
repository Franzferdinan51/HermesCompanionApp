package com.duckets.hermescompanion.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.duckets.hermescompanion.protocol.HermesCredentialStore
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Secret storage backed by the Android Keystore (AES-256/GCM), the native
 * equivalent of the Flutter app's flutter_secure_storage. Values are
 * stored as base64(iv || ciphertext) in a private SharedPreferences file.
 * Holds the same keys as the Flutter app: the gadget device key, the
 * OpenRouter API key, the Home Assistant token and the MQTT password.
 */
class SecureStore(context: Context) {
    private val prefs = context.getSharedPreferences("hermes_secrets", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    fun read(key: String): String? {
        val stored = prefs.getString(key, null) ?: return null
        return try {
            val raw = Base64.decode(stored, Base64.DEFAULT)
            val iv = raw.copyOfRange(0, 12)
            val ct = raw.copyOfRange(12, raw.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    fun write(key: String, value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val ct = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val raw = cipher.iv + ct
        prefs.edit().putString(key, Base64.encodeToString(raw, Base64.DEFAULT)).apply()
    }

    fun delete(key: String) {
        prefs.edit().remove(key).apply()
    }

    companion object {
        private const val ALIAS = "hermes_companion_secrets"
        const val KEY_DEVICE_KEY = "hermes_gadget_device_key"
        const val KEY_OPENROUTER_API_KEY = "hermes_openrouter_api_key"
        const val KEY_HOME_ASSISTANT_TOKEN = "hermes_home_assistant_token"
        const val KEY_MQTT_PASSWORD = "hermes_mqtt_password"
    }
}

/** The gadget credential store on top of [SecureStore]. */
class SecureHermesCredentialStore(private val secure: SecureStore) : HermesCredentialStore {
    override fun readDeviceKey(): String? = secure.read(SecureStore.KEY_DEVICE_KEY)
    override fun writeDeviceKey(keyBase64: String) =
        secure.write(SecureStore.KEY_DEVICE_KEY, keyBase64)

    override fun deleteDeviceKey() = secure.delete(SecureStore.KEY_DEVICE_KEY)
}
