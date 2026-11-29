package com.secretvault.core.crypto

import java.security.SecureRandom
import java.util.Base64

internal val secureRandom: SecureRandom by lazy { SecureRandom() }

fun randomBytes(n: Int): ByteArray = ByteArray(n).also { secureRandom.nextBytes(it) }

/** Overwrites sensitive material. Call as soon as a key or password is no longer needed. */
fun ByteArray.wipe() = fill(0)
fun CharArray.wipe() = fill('\u0000')

fun ByteArray.b64(): String = Base64.getEncoder().encodeToString(this)
fun String.unb64(): ByteArray = Base64.getDecoder().decode(this)

/** UTF-8 encode a CharArray without creating an immutable String copy of the secret. */
fun CharArray.utf8(): ByteArray {
    val buf = Charsets.UTF_8.newEncoder().encode(java.nio.CharBuffer.wrap(this))
    val out = ByteArray(buf.remaining())
    buf.get(out)
    if (buf.hasArray()) buf.array().fill(0)
    return out
}
