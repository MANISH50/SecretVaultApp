package com.secretvault.core

import com.secretvault.core.model.Masking
import com.secretvault.core.model.VersionHistory
import com.secretvault.core.policy.PasswordGenerator
import com.secretvault.core.policy.PasswordPolicy
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class PolicyTest {
    @Test
    fun `master password policy`() {
        assertTrue(PasswordPolicy.problems("short".toCharArray()).isNotEmpty())
        assertTrue(PasswordPolicy.problems("MyPassword123!".toCharArray()).isNotEmpty()) // common word
        assertTrue(PasswordPolicy.problems("Manish-Vault-2026!".toCharArray(), "manish").isNotEmpty())
        assertEquals(emptyList(), PasswordPolicy.problems("Tr0ub4dor&Horse".toCharArray()))
        assertEquals(PasswordPolicy.Strength.WEAK, PasswordPolicy.strength("abc".toCharArray()))
    }

    @Test
    fun `generated passwords satisfy the policy`() {
        repeat(200) {
            val p = PasswordGenerator.generate(20)
            assertEquals(20, p.size)
            assertEquals(emptyList(), PasswordPolicy.problems(p).filterNot { it.startsWith("Avoid") })
        }
    }

    @Test
    fun `mask hides value and length until revealed`() {
        assertEquals(Masking.MASK, Masking.display("a", revealed = false))
        assertEquals(Masking.MASK, Masking.display("a-very-long-password", revealed = false))
        assertEquals("pw", Masking.display("pw", revealed = true))
    }

    @Test
    fun `only three old versions are kept`() {
        assertEquals(listOf(2, 1), VersionHistory.versionsToPrune(listOf(1, 2, 3, 4, 5)))
        assertEquals(emptyList(), VersionHistory.versionsToPrune(listOf(1, 2, 3)))
    }
}
