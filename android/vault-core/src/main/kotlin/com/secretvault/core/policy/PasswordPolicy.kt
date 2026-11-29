package com.secretvault.core.policy

import com.secretvault.core.crypto.secureRandom

/** Master password rules (NIST SP 800-63B length-first, plus character variety for strength). */
object PasswordPolicy {
    const val MIN_LENGTH = 12
    const val MAX_LENGTH = 128

    enum class Strength { WEAK, FAIR, GOOD, STRONG }

    fun problems(password: CharArray, userId: String = ""): List<String> {
        val out = mutableListOf<String>()
        if (password.size < MIN_LENGTH) out += "At least $MIN_LENGTH characters"
        if (password.size > MAX_LENGTH) out += "At most $MAX_LENGTH characters"
        if (password.none { it.isUpperCase() }) out += "An upper-case letter"
        if (password.none { it.isLowerCase() }) out += "A lower-case letter"
        if (password.none { it.isDigit() }) out += "A number"
        if (password.all { it.isLetterOrDigit() }) out += "A symbol"
        if (userId.length >= 3 && String(password).contains(userId, ignoreCase = true)) out += "Must not contain your user ID"
        if (COMMON.any { String(password).lowercase().contains(it) }) out += "Avoid common words like \"password\""
        return out
    }

    fun strength(password: CharArray): Strength {
        var classes = 0
        if (password.any { it.isLowerCase() }) classes++
        if (password.any { it.isUpperCase() }) classes++
        if (password.any { it.isDigit() }) classes++
        if (password.any { !it.isLetterOrDigit() }) classes++
        val unique = password.toSet().size
        val score = password.size / 4 + classes * 2 + unique / 4
        return when {
            password.size < MIN_LENGTH || classes < 3 -> Strength.WEAK
            score < 12 -> Strength.FAIR
            score < 18 -> Strength.GOOD
            else -> Strength.STRONG
        }
    }

    private val COMMON = listOf("password", "qwerty", "123456", "letmein", "welcome", "admin", "secretvault")
}

/** Cryptographically random password generator for vault entries. */
object PasswordGenerator {
    private const val LOWER = "abcdefghijkmnopqrstuvwxyz"
    private const val UPPER = "ABCDEFGHJKLMNPQRSTUVWXYZ"
    private const val DIGITS = "23456789"
    private const val SYMBOLS = "!@#\$%^&*()-_=+[]{};:,.?"

    fun generate(length: Int = 20, symbols: Boolean = true): CharArray {
        require(length in 8..128)
        val sets = buildList { add(LOWER); add(UPPER); add(DIGITS); if (symbols) add(SYMBOLS) }
        val all = sets.joinToString("")
        val out = CharArray(length) { all[secureRandom.nextInt(all.length)] }
        // Guarantee at least one character from every set, at random positions.
        val positions = (0 until length).shuffled(secureRandom).take(sets.size)
        sets.forEachIndexed { i, set -> out[positions[i]] = set[secureRandom.nextInt(set.length)] }
        return out
    }
}
