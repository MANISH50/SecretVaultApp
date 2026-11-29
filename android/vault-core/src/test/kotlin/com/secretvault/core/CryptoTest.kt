package com.secretvault.core

import com.secretvault.core.crypto.AccountCrypto
import com.secretvault.core.crypto.Aead
import com.secretvault.core.crypto.DecryptionException
import com.secretvault.core.crypto.Kdf
import com.secretvault.core.crypto.KdfParams
import com.secretvault.core.crypto.RecoveryCode
import com.secretvault.core.crypto.randomBytes
import com.secretvault.core.model.EntryCodec
import com.secretvault.core.model.SecretEntry
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class CryptoTest {
    private val crypto = AccountCrypto(FAST)

    @Test
    fun `argon2id is deterministic and salt sensitive`() {
        val a = Kdf.argon2id("password".toByteArray(), ByteArray(16) { 1 }, FAST)
        val b = Kdf.argon2id("password".toByteArray(), ByteArray(16) { 1 }, FAST)
        val c = Kdf.argon2id("password".toByteArray(), ByteArray(16) { 2 }, FAST)
        assertContentEquals(a, b)
        assertFalse(a.contentEquals(c))
        assertEquals(32, a.size)
    }

    @Test
    fun `kdf params round trip and reject weak memory`() {
        assertEquals(KdfParams.MASTER, KdfParams.decode(KdfParams.MASTER.encode()))
        assertEquals("argon2id;m=65536;t=3;p=1", KdfParams.MASTER.encode())
        assertFailsWith<IllegalArgumentException> { KdfParams(1024, 3, 1) }
    }

    @Test
    fun `aead round trip and tamper detection`() {
        val key = randomBytes(32)
        val blob = Aead.encrypt(key, "secret".toByteArray(), "ctx".toByteArray())
        assertEquals("secret", Aead.decrypt(key, blob, "ctx".toByteArray()).decodeToString())

        val tampered = blob.copyOf().also { it[it.size - 1] = (it[it.size - 1].toInt() xor 1).toByte() }
        assertFailsWith<DecryptionException> { Aead.decrypt(key, tampered, "ctx".toByteArray()) }
        assertFailsWith<DecryptionException> { Aead.decrypt(key, blob, "other".toByteArray()) }
        assertFailsWith<DecryptionException> { Aead.decrypt(randomBytes(32), blob, "ctx".toByteArray()) }
    }

    @Test
    fun `nonces are never reused`() {
        val key = randomBytes(32)
        val a = Aead.encrypt(key, "x".toByteArray(), byteArrayOf())
        val b = Aead.encrypt(key, "x".toByteArray(), byteArrayOf())
        assertFalse(a.copyOf(12).contentEquals(b.copyOf(12)))
    }

    @Test
    fun `register then unlock with the same password`() {
        val reg = crypto.createAccount("Correct-Horse-9".toCharArray(), "Green Valley")
        assertEquals(32, reg.authKey.size)
        assertEquals(60, reg.wrappedVaultKey.size) // matches server validation
        assertEquals(60, reg.recoveryWrappedVaultKey.size)

        val keys = crypto.derivePasswordKeys("Correct-Horse-9".toCharArray(), reg.clientSalt)
        assertContentEquals(reg.authKey, keys.authKey)
        assertContentEquals(reg.vaultKey, crypto.unlockVault(keys.masterKey, reg.wrappedVaultKey))
        assertFalse(keys.authKey.contentEquals(keys.masterKey), "auth and encryption keys must be independent")
    }

    @Test
    fun `wrong password cannot unwrap the vault key`() {
        val reg = crypto.createAccount("Correct-Horse-9".toCharArray(), "answer")
        val wrong = crypto.derivePasswordKeys("Correct-Horse-8".toCharArray(), reg.clientSalt)
        assertNotEquals(reg.authKey.toList(), wrong.authKey.toList())
        assertFailsWith<DecryptionException> { crypto.unlockVault(wrong.masterKey, reg.wrappedVaultKey) }
    }

    @Test
    fun `password change keeps the vault key and existing items readable`() {
        val reg = crypto.createAccount("Old-Password-1".toCharArray(), "answer")
        val id = UUID.randomUUID()
        val blob = EntryCodec.encrypt(reg.vaultKey, id, SecretEntry(title = "Bank", password = "p@ss"))

        val (newAuth, newWrapped) = crypto.rewrapForNewPassword("New-Password-2".toCharArray(), reg.clientSalt, FAST, reg.vaultKey)
        assertFalse(newAuth.contentEquals(reg.authKey))

        val keys = crypto.derivePasswordKeys("New-Password-2".toCharArray(), reg.clientSalt)
        val vaultKey = crypto.unlockVault(keys.masterKey, newWrapped)
        assertEquals("p@ss", EntryCodec.decrypt(vaultKey, id, blob).password)
    }

    @Test
    fun `forgot password recovery with code and answer`() {
        val reg = crypto.createAccount("Old-Password-1".toCharArray(), "  Green   VALLEY ")
        val code = String(reg.recoveryCode)

        val recovered = crypto.recover(code.lowercase().toCharArray(), "green valley", reg.recoverySalt, reg.recoveryWrappedVaultKey)
        assertContentEquals(reg.vaultKey, recovered.vaultKey)
        assertContentEquals(reg.recoveryAuthKey, recovered.recoveryAuthKey)

        assertFailsWith<DecryptionException> {
            crypto.recover(code.toCharArray(), "wrong answer", reg.recoverySalt, reg.recoveryWrappedVaultKey)
        }
        val otherCode = RecoveryCode.generate()
        assertFailsWith<DecryptionException> {
            crypto.recover(otherCode, "green valley", reg.recoverySalt, reg.recoveryWrappedVaultKey)
        }
    }

    @Test
    fun `recovery code format and normalisation`() {
        val code = String(RecoveryCode.generate())
        assertTrue(Regex("^([0-9A-HJKMNP-TV-Z]{4}-){5}[0-9A-HJKMNP-TV-Z]{4}$").matches(code), code)
        val messy = code.replace("-", " ").lowercase()
        assertEquals(code.replace("-", ""), String(RecoveryCode.normalise(messy.toCharArray())))
        assertFailsWith<IllegalArgumentException> { RecoveryCode.normalise("ABC".toCharArray()) }
        // 1000 codes, no collisions.
        assertEquals(1000, (1..1000).map { String(RecoveryCode.generate()) }.toSet().size)
    }

    @Test
    fun `entry ciphertext is bound to its item id`() {
        val key = randomBytes(32)
        val a = UUID.randomUUID()
        val blob = EntryCodec.encrypt(key, a, SecretEntry(title = "Mail", username = "me", password = "pw"))
        assertEquals("pw", EntryCodec.decrypt(key, a, blob).password)
        assertFailsWith<DecryptionException> { EntryCodec.decrypt(key, UUID.randomUUID(), blob) }
        assertFalse(blob.toString(Charsets.ISO_8859_1).contains("Mail"))
    }

    @Test
    fun `answer normalisation matches server`() {
        assertEquals("green valley high", AccountCrypto.normaliseAnswer("  Green\tValley   HIGH "))
    }
}
