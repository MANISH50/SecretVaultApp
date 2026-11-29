package com.secretvault.core

import com.secretvault.core.crypto.Aead
import com.secretvault.core.crypto.KdfParams
import com.secretvault.core.crypto.randomBytes
import com.secretvault.core.pin.HardwareKeyWrapper
import com.secretvault.core.pin.SecureStore

/** Minimum allowed Argon2 cost keeps tests quick while exercising the real code path. */
val FAST = KdfParams(KdfParams.MIN_MEMORY_KIB, 1, 1)

class MemoryStore : SecureStore {
    val map = HashMap<String, ByteArray>()
    override fun get(key: String) = map[key]?.copyOf()
    override fun put(key: String, value: ByteArray) { map[key] = value.copyOf() }
    override fun remove(key: String) { map.remove(key) }
}

/** Stands in for an Android Keystore AES key. */
class FakeHardware : HardwareKeyWrapper {
    private var key: ByteArray? = randomBytes(32)
    var destroyed = false
    private val aad = "hw".toByteArray()
    override fun wrap(plain: ByteArray) = Aead.encrypt(key ?: error("destroyed"), plain, aad)
    override fun unwrap(blob: ByteArray) = Aead.decrypt(key ?: error("destroyed"), blob, aad)
    override fun destroy() { key = null; destroyed = true }
}
