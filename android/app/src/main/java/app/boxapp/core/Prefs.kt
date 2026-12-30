package app.boxapp.core

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Small string storage; an empty value is the same as none. */
interface Prefs {
    operator fun get(key: String): String
    operator fun set(key: String, value: String)
}

class MemoryPrefs : Prefs {
    private val values = HashMap<String, String>()
    override fun get(key: String) = values[key] ?: ""
    override fun set(key: String, value: String) { values[key] = value }
}

class PlainPrefs(context: Context) : Prefs {
    private val store: SharedPreferences = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    override fun get(key: String) = store.getString(key, null) ?: ""
    override fun set(key: String, value: String) = store.edit { putString(key, value) }
}

/** Encrypts values with a key that never leaves the phone's secure hardware. */
class SecretPrefs(context: Context) : Prefs {
    private val store: SharedPreferences = context.getSharedPreferences("secrets", Context.MODE_PRIVATE)

    override fun get(key: String): String {
        val saved = store.getString(key, null) ?: return ""
        // Unreadable, e.g. after the system reset its keys: the user enters the secret again.
        return runCatching {
            val bytes = Base64.decode(saved, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(ALGORITHM)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_LENGTH))
            cipher.updateAAD(key.encodeToByteArray())
            cipher.doFinal(bytes, IV_LENGTH, bytes.size - IV_LENGTH).decodeToString()
        }.getOrDefault("")
    }

    override fun set(key: String, value: String) {
        if (value.isEmpty()) return store.edit { remove(key) }
        val cipher = Cipher.getInstance(ALGORITHM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(key.encodeToByteArray())
        val bytes = cipher.iv + cipher.doFinal(value.encodeToByteArray())
        store.edit { putString(key, Base64.encodeToString(bytes, Base64.NO_WRAP)) }
    }

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).build(),
            )
            generateKey()
        }
    }

    private companion object {
        const val ALIAS = "secrets"
        const val ALGORITHM = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
    }
}
