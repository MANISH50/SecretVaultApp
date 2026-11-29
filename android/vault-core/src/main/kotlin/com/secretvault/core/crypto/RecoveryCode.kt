package com.secretvault.core.crypto

/**
 * 120-bit recovery code shown once at sign-up, formatted "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX".
 * Crockford base32 (no I, L, O, U) so it is easy to write down and type back.
 */
object RecoveryCode {
    private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    const val LENGTH = 24 // 24 chars x 5 bits = 120 bits

    fun generate(): CharArray {
        val raw = randomBytes(15)
        val out = CharArray(LENGTH + LENGTH / 4 - 1)
        var o = 0
        for (k in 0 until LENGTH) {
            if (k > 0 && k % 4 == 0) out[o++] = '-'
            var v = 0
            for (b in 0 until 5) {
                val bit = k * 5 + b
                v = (v shl 1) or ((raw[bit / 8].toInt() shr (7 - bit % 8)) and 1)
            }
            out[o++] = ALPHABET[v]
        }
        raw.wipe()
        return out
    }

    /** Upper-cases, strips separators/spaces and maps easily-confused letters (O→0, I/L→1). */
    fun normalise(input: CharArray): CharArray {
        val out = CharArray(LENGTH)
        var n = 0
        for (c in input) {
            val u = when (val up = c.uppercaseChar()) {
                'O' -> '0'
                'I', 'L' -> '1'
                else -> up
            }
            if (u == '-' || u.isWhitespace()) continue
            require(u in ALPHABET) { "Invalid character in recovery code" }
            require(n < LENGTH) { "Recovery code must have $LENGTH characters" }
            out[n++] = u
        }
        require(n == LENGTH) { "Recovery code must have $LENGTH characters" }
        return out
    }
}
