package com.secretvault.core.crypto

import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.Argon2BytesGenerator
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.params.Argon2Parameters
import org.bouncycastle.crypto.params.HKDFParameters

/** Argon2id cost parameters; serialised as "argon2id;m=65536;t=3;p=1" and stored on the server. */
data class KdfParams(val memoryKiB: Int, val iterations: Int, val parallelism: Int) {
    init {
        require(memoryKiB >= MIN_MEMORY_KIB) { "Argon2 memory below the 19 MiB minimum" }
        require(iterations in 1..10 && parallelism in 1..8)
    }

    fun encode() = "argon2id;m=$memoryKiB;t=$iterations;p=$parallelism"

    companion object {
        const val MIN_MEMORY_KIB = 19 * 1024

        /** Master password: 64 MiB, 3 passes (OWASP 2024+ recommendation range). */
        val MASTER = KdfParams(64 * 1024, 3, 1)

        /** Device PIN: lighter because the result is also wrapped by a hardware Keystore key. */
        val PIN = KdfParams(MIN_MEMORY_KIB, 2, 1)

        fun decode(s: String): KdfParams {
            val parts = s.split(';')
            require(parts.size == 4 && parts[0] == "argon2id") { "Unsupported KDF: $s" }
            val kv = parts.drop(1).associate { it.substringBefore('=') to it.substringAfter('=').toInt() }
            return KdfParams(kv.getValue("m"), kv.getValue("t"), kv.getValue("p"))
        }
    }
}

object Kdf {
    fun argon2id(secret: ByteArray, salt: ByteArray, p: KdfParams, length: Int = 32): ByteArray {
        val params = Argon2Parameters.Builder(Argon2Parameters.ARGON2_id)
            .withVersion(Argon2Parameters.ARGON2_VERSION_13)
            .withSalt(salt)
            .withMemoryAsKB(p.memoryKiB)
            .withIterations(p.iterations)
            .withParallelism(p.parallelism)
            .build()
        val gen = Argon2BytesGenerator().apply { init(params) }
        return ByteArray(length).also { gen.generateBytes(secret, it) }
    }

    /** HKDF-SHA256 expand so one stretched secret yields independent keys for different purposes. */
    fun hkdf(ikm: ByteArray, info: String, length: Int = 32): ByteArray {
        val gen = HKDFBytesGenerator(SHA256Digest())
        gen.init(HKDFParameters(ikm, null, info.toByteArray()))
        return ByteArray(length).also { gen.generateBytes(it, 0, length) }
    }
}
