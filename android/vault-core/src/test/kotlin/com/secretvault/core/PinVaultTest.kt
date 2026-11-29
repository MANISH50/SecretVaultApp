package com.secretvault.core

import com.secretvault.core.crypto.randomBytes
import com.secretvault.core.pin.PinException
import com.secretvault.core.pin.PinPolicy
import com.secretvault.core.pin.PinVault
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PinVaultTest {
    private val store = MemoryStore()
    private val hw = FakeHardware()
    private val vault = PinVault(store, hw, FAST)
    private val vaultKey = randomBytes(32)

    @Test
    fun `correct pin unlocks the vault key`() {
        vault.setUp("482915".toCharArray(), vaultKey)
        assertContentEquals(vaultKey, vault.unlock("482915".toCharArray()))
    }

    @Test
    fun `wrong pin reports attempts left and success resets the counter`() {
        vault.setUp("482915".toCharArray(), vaultKey)
        val e = assertFailsWith<PinException.WrongPin> { vault.unlock("000001".toCharArray()) }
        assertEquals(4, e.attemptsLeft)
        vault.unlock("482915".toCharArray())
        assertEquals(5, vault.attemptsLeft())
    }

    @Test
    fun `five wrong pins wipe local key material`() {
        vault.setUp("482915".toCharArray(), vaultKey)
        repeat(4) { assertFailsWith<PinException.WrongPin> { vault.unlock("111112".toCharArray()) } }
        assertFailsWith<PinException.LockedOut> { vault.unlock("111112".toCharArray()) }
        assertTrue(hw.destroyed)
        assertFalse(vault.isSetUp)
        assertFailsWith<PinException.NotSetUp> { vault.unlock("482915".toCharArray()) }
    }

    @Test
    fun `deleting the attempt counter counts as tampering`() {
        vault.setUp("482915".toCharArray(), vaultKey)
        store.remove("pin.attempts")
        assertFailsWith<PinException.LockedOut> { vault.unlock("482915".toCharArray()) }
    }

    @Test
    fun `pin is not stored in the clear`() {
        vault.setUp("482915".toCharArray(), vaultKey)
        store.map.values.forEach { assertFalse(it.toString(Charsets.ISO_8859_1).contains("482915")) }
    }

    @Test
    fun `pin policy`() {
        assertNotNull(PinPolicy.validate("12345".toCharArray()))
        assertNotNull(PinPolicy.validate("123456".toCharArray()))
        assertNotNull(PinPolicy.validate("654321".toCharArray()))
        assertNotNull(PinPolicy.validate("777777".toCharArray()))
        assertNotNull(PinPolicy.validate("12a456".toCharArray()))
        assertNull(PinPolicy.validate("482915".toCharArray()))
    }
}
