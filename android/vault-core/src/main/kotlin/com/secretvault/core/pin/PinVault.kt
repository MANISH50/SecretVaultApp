package com.secretvault.core.pin

import com.secretvault.core.crypto.Aead
import com.secretvault.core.crypto.DecryptionException
import com.secretvault.core.crypto.Kdf
import com.secretvault.core.crypto.KdfParams
import com.secretvault.core.crypto.randomBytes
import com.secretvault.core.crypto.utf8
import com.secretvault.core.crypto.wipe
import java.nio.ByteBuffer

/** A non-exportable hardware key (Android Keystore / StrongBox on the phone). */
interface HardwareKeyWrapper {
    fun wrap(plain: ByteArray): ByteArray
    fun unwrap(blob: ByteArray): ByteArray
    /** Deletes the hardware key, making everything it wrapped unrecoverable. */
    fun destroy()
}

/** App-private key/value storage for (already encrypted) blobs. */
interface SecureStore {
    fun get(key: String): ByteArray?
    fun put(key: String, value: ByteArray)
    fun remove(key: String)
}

sealed class PinException(message: String) : Exception(message) {
    class WrongPin(val attemptsLeft: Int) : PinException("Wrong PIN. $attemptsLeft attempt(s) left.")
    class LockedOut : PinException("Too many wrong PINs. PIN unlock was disabled on this device; sign in again with your master password.")
    class NotSetUp : PinException("No PIN is set up on this device.")
}

object PinPolicy {
    const val MIN_LENGTH = 6
    const val MAX_LENGTH = 12

    /** Returns an error message, or null if the PIN is acceptable. */
    fun validate(pin: CharArray): String? {
        if (pin.size !in MIN_LENGTH..MAX_LENGTH || pin.any { it !in '0'..'9' })
            return "PIN must be $MIN_LENGTH–$MAX_LENGTH digits."
        if (pin.all { it == pin[0] }) return "PIN can't be one repeated digit."
        val diffs = (1 until pin.size).map { pin[it] - pin[it - 1] }.toSet()
        if (diffs == setOf(1) || diffs == setOf(-1)) return "PIN can't be a simple sequence."
        return null
    }
}

/**
 * Device-bound PIN unlock (the third login factor).
 *
 *   localBlob = Keystore.wrap( AES-GCM( Argon2id(PIN, salt), VaultKey ) )
 *
 * A correct PIN is proven by a valid GCM tag; no PIN hash is stored. The blob is useless off the
 * device because the outer key lives in secure hardware. The failed-attempt counter is written
 * *before* each check (so cutting power mid-attempt doesn't give free guesses) and after
 * [maxAttempts] failures the PIN-wrapped key and its hardware key are destroyed (the encrypted
 * vault itself is kept: it can still be opened with the master password).
 */
class PinVault(
    private val store: SecureStore,
    private val hardware: HardwareKeyWrapper,
    private val kdf: KdfParams = KdfParams.PIN,
    private val maxAttempts: Int = 5,
) {
    val isSetUp: Boolean get() = store.get(BLOB) != null

    fun setUp(pin: CharArray, vaultKey: ByteArray) {
        PinPolicy.validate(pin)?.let { throw IllegalArgumentException(it) }
        val salt = randomBytes(16)
        val pinKey = derive(pin, salt)
        val inner = Aead.wrapKey(pinKey, vaultKey)
        pinKey.wipe()
        store.put(SALT, salt)
        store.put(BLOB, hardware.wrap(inner))
        inner.wipe()
        writeAttempts(0)
    }

    /** Returns the Vault Key. Caller must wipe it when the vault is locked again. */
    fun unlock(pin: CharArray): ByteArray {
        val blob = store.get(BLOB) ?: throw PinException.NotSetUp()
        val salt = store.get(SALT) ?: throw PinException.NotSetUp()
        val attempts = readAttempts()
        if (attempts >= maxAttempts) {
            wipe()
            throw PinException.LockedOut()
        }
        writeAttempts(attempts + 1)

        val pinKey = derive(pin, salt)
        val inner = hardware.unwrap(blob)
        try {
            val vaultKey = Aead.unwrapKey(pinKey, inner)
            writeAttempts(0)
            return vaultKey
        } catch (e: DecryptionException) {
            val used = attempts + 1
            if (used >= maxAttempts) {
                wipe()
                throw PinException.LockedOut()
            }
            throw PinException.WrongPin(maxAttempts - used)
        } finally {
            pinKey.wipe()
            inner.wipe()
        }
    }

    fun attemptsLeft(): Int = (maxAttempts - readAttempts()).coerceAtLeast(0)

    /** Erases the PIN-protected key copy and the hardware key. */
    fun wipe() {
        store.remove(BLOB)
        store.remove(SALT)
        store.remove(ATTEMPTS)
        hardware.destroy()
    }

    private fun derive(pin: CharArray, salt: ByteArray): ByteArray {
        val bytes = pin.utf8()
        try {
            return Kdf.argon2id(bytes, salt, kdf)
        } finally {
            bytes.wipe()
        }
    }

    // The counter is hardware-wrapped so it can't simply be edited in the app's files.
    private fun readAttempts(): Int {
        val raw = store.get(ATTEMPTS) ?: return maxAttempts // missing counter = treat as tampered
        return try {
            ByteBuffer.wrap(hardware.unwrap(raw)).int
        } catch (e: Exception) {
            maxAttempts
        }
    }

    private fun writeAttempts(n: Int) = store.put(ATTEMPTS, hardware.wrap(ByteBuffer.allocate(4).putInt(n).array()))

    private companion object {
        const val BLOB = "pin.blob"
        const val SALT = "pin.salt"
        const val ATTEMPTS = "pin.attempts"
    }
}
