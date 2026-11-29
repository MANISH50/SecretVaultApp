package com.secretvault.core.crypto

import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class DecryptionException(message: String) : Exception(message)

/**
 * AES-256-GCM. Output layout: nonce(12) || ciphertext || tag(16).
 * A fresh random nonce is used for every encryption. Associated data binds a ciphertext
 * to its context (e.g. an item ID) so it can't be moved elsewhere by a malicious server.
 */
object Aead {
    const val NONCE_LEN = 12
    const val TAG_BITS = 128
    const val OVERHEAD = NONCE_LEN + TAG_BITS / 8

    fun encrypt(key: ByteArray, plaintext: ByteArray, aad: ByteArray): ByteArray {
        require(key.size == 32) { "AES-256 key required" }
        val nonce = randomBytes(NONCE_LEN)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, nonce))
        cipher.updateAAD(aad)
        return nonce + cipher.doFinal(plaintext)
    }

    fun decrypt(key: ByteArray, blob: ByteArray, aad: ByteArray): ByteArray {
        require(key.size == 32) { "AES-256 key required" }
        if (blob.size < OVERHEAD) throw DecryptionException("Ciphertext too short")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"),
            GCMParameterSpec(TAG_BITS, blob, 0, NONCE_LEN))
        cipher.updateAAD(aad)
        return try {
            cipher.doFinal(blob, NONCE_LEN, blob.size - NONCE_LEN)
        } catch (e: AEADBadTagException) {
            throw DecryptionException("Wrong key or tampered data")
        }
    }

    val VAULT_KEY_AAD = "secretvault:vault-key:v1".toByteArray()

    fun wrapKey(kek: ByteArray, key: ByteArray) = encrypt(kek, key, VAULT_KEY_AAD)
    fun unwrapKey(kek: ByteArray, wrapped: ByteArray) = decrypt(kek, wrapped, VAULT_KEY_AAD)
}
