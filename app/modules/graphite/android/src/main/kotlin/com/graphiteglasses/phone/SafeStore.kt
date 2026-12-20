package com.graphiteglasses.phone

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Saves the sign-in encrypted. The key is made inside the phone's Keystore and can't leave it. */
class SafeStore(context: Context) : ChatGPT.Store {
    private val file = context.getSharedPreferences("chatgpt", Context.MODE_PRIVATE)

    @Synchronized
    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(NAME, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
            generateKey()
        }
    }

    override fun read(name: String): String? = runCatching {
        val all = Base64.decode(file.getString(name, null) ?: return null, Base64.NO_WRAP)
        val c = Cipher.getInstance(MODE).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, all, 0, 12)); updateAAD(name.toByteArray()) }
        String(c.doFinal(all, 12, all.size - 12))
    }.getOrNull()

    override fun write(name: String, value: String?) {
        if (value == null) return file.edit().remove(name).apply()
        val c = Cipher.getInstance(MODE).apply { init(Cipher.ENCRYPT_MODE, key()); updateAAD(name.toByteArray()) }
        file.edit().putString(name, Base64.encodeToString(c.iv + c.doFinal(value.toByteArray()), Base64.NO_WRAP)).apply()
    }

    private companion object {
        const val NAME = "graphite.chatgpt"
        const val MODE = "AES/GCM/NoPadding"
    }
}
