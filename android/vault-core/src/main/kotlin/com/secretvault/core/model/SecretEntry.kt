package com.secretvault.core.model

import com.secretvault.core.crypto.Aead
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

@Serializable
enum class EntryType { PASSWORD, CARD, NOTE, IDENTITY, OTHER }

@Serializable
data class CustomField(val name: String, val value: String, val hidden: Boolean = true)

/**
 * The plaintext of one vault entry. It only exists in memory on the phone; on disk
 * (SQLCipher) and in Azure SQL it is always AES-256-GCM ciphertext under the Vault Key.
 */
@Serializable
data class SecretEntry(
    val type: EntryType = EntryType.PASSWORD,
    val title: String,
    val username: String = "",
    val password: String = "",
    val url: String = "",
    val notes: String = "",
    val fields: List<CustomField> = emptyList(),
    val modifiedAt: Long = System.currentTimeMillis(),
)

object EntryCodec {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    /** AAD binds the ciphertext to its item ID so a server can't swap entries around. */
    private fun aad(id: UUID) = "secretvault:item:v1:$id".toByteArray()

    fun encrypt(vaultKey: ByteArray, id: UUID, entry: SecretEntry): ByteArray {
        val plain = json.encodeToString(entry).toByteArray()
        try {
            return Aead.encrypt(vaultKey, plain, aad(id))
        } finally {
            plain.fill(0)
        }
    }

    fun decrypt(vaultKey: ByteArray, id: UUID, blob: ByteArray): SecretEntry {
        val plain = Aead.decrypt(vaultKey, blob, aad(id))
        try {
            return json.decodeFromString(plain.decodeToString())
        } finally {
            plain.fill(0)
        }
    }
}
