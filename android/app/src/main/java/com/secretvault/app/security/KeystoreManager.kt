package com.secretvault.app.security

import android.content.Context
import android.content.pm.PackageManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import com.secretvault.core.pin.HardwareKeyWrapper
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Android Keystore wrapper. All keys are generated inside secure hardware (StrongBox when the
 * phone has it, otherwise the TEE), are non-exportable, and only usable while the phone is unlocked.
 */
class KeystoreManager(context: Context) {
    private val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
    private val hasStrongBox = context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)

    /** AES-256-GCM key in hardware used to wrap small secrets (PIN blob, DB passphrase, refresh token). */
    fun aesWrapper(alias: String): HardwareKeyWrapper = object : HardwareKeyWrapper {
        override fun wrap(plain: ByteArray): ByteArray {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateAes(alias)) // Keystore picks a random IV
            val iv = cipher.iv
            return byteArrayOf(iv.size.toByte()) + iv + cipher.doFinal(plain)
        }

        override fun unwrap(blob: ByteArray): ByteArray {
            val ivLen = blob[0].toInt()
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateAes(alias), GCMParameterSpec(128, blob, 1, ivLen))
            return cipher.doFinal(blob, 1 + ivLen, blob.size - 1 - ivLen)
        }

        override fun destroy() {
            if (ks.containsAlias(alias)) ks.deleteEntry(alias)
        }
    }

    // ---- Device identity key (third login factor) ----

    /** X.509 SubjectPublicKeyInfo of the device's EC P-256 key, sent to the server at enrollment. */
    fun devicePublicKey(): ByteArray {
        if (!ks.containsAlias(DEVICE_KEY)) createDeviceKey()
        return ks.getCertificate(DEVICE_KEY).publicKey.encoded
    }

    /** ECDSA-SHA256 signature (DER). Only called after the user's PIN was verified locally. */
    fun signWithDeviceKey(message: ByteArray): ByteArray {
        val key = ks.getKey(DEVICE_KEY, null) as PrivateKey
        return Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(message)
            sign()
        }
    }

    fun hasDeviceKey() = ks.containsAlias(DEVICE_KEY)

    fun deleteDeviceKey() {
        if (ks.containsAlias(DEVICE_KEY)) ks.deleteEntry(DEVICE_KEY)
    }

    private fun createDeviceKey() {
        fun spec(strongBox: Boolean) = KeyGenParameterSpec.Builder(DEVICE_KEY, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUnlockedDeviceRequired(true)
            .setIsStrongBoxBacked(strongBox)
            .build()
        val gen = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ANDROID_KEYSTORE)
        try {
            gen.initialize(spec(hasStrongBox))
            gen.generateKeyPair()
        } catch (e: StrongBoxUnavailableException) {
            gen.initialize(spec(false))
            gen.generateKeyPair()
        }
    }

    private fun getOrCreateAes(alias: String): SecretKey {
        (ks.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        fun spec(strongBox: Boolean) = KeyGenParameterSpec.Builder(
            alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .setUnlockedDeviceRequired(true)
            .setIsStrongBoxBacked(strongBox)
            .build()
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        return try {
            gen.init(spec(hasStrongBox))
            gen.generateKey()
        } catch (e: StrongBoxUnavailableException) {
            gen.init(spec(false))
            gen.generateKey()
        }
    }

    /** Removes every key this app created (used on sign-out / account removal). */
    fun deleteAll() {
        ks.aliases().toList().forEach { ks.deleteEntry(it) }
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val DEVICE_KEY = "sv_device_sign"
        const val PIN_KEY = "sv_pin_wrap"
        const val DB_KEY = "sv_db_wrap"
        const val TOKEN_KEY = "sv_token_wrap"
    }
}
