package com.secretvault.core.crypto

/** Keys derived from the master password. authKey goes to the server; masterKey never leaves the phone. */
class PasswordKeys(val authKey: ByteArray, val masterKey: ByteArray) {
    fun wipe() { authKey.wipe(); masterKey.wipe() }
}

/** Everything the phone sends to /auth/register, plus what it must keep or show to the user. */
class RegistrationMaterial(
    val clientSalt: ByteArray,
    val kdfParams: String,
    val authKey: ByteArray,
    val wrappedVaultKey: ByteArray,
    val recoveryWrappedVaultKey: ByteArray,
    val recoverySalt: ByteArray,
    val recoveryAuthKey: ByteArray,
    /** Show exactly once, then wipe. */
    val recoveryCode: CharArray,
    /** Keep only in memory while the vault is unlocked. */
    val vaultKey: ByteArray,
)

class RecoveredVault(val recoveryAuthKey: ByteArray, val vaultKey: ByteArray)

/**
 * Zero-knowledge key hierarchy:
 *
 *   master password --Argon2id(clientSalt)--> stretched --HKDF--> authKey   (server stores Argon2id(authKey))
 *                                                         \--HKDF--> masterKey --AES-GCM wraps--> Vault Key
 *   recovery code + security answer --Argon2id(recoverySalt)--> --HKDF--> recoveryAuthKey (server stores hash)
 *                                                                 \--HKDF--> recoveryKey --wraps--> Vault Key
 *
 * Vault items are encrypted with the random Vault Key, so changing the password only re-wraps one key.
 */
class AccountCrypto(private val params: KdfParams = KdfParams.MASTER) {

    fun derivePasswordKeys(password: CharArray, clientSalt: ByteArray, p: KdfParams = params): PasswordKeys {
        val pw = password.utf8()
        try {
            val stretched = Kdf.argon2id(pw, clientSalt, p)
            return try {
                PasswordKeys(Kdf.hkdf(stretched, "secretvault:auth:v1"), Kdf.hkdf(stretched, "secretvault:enc:v1"))
            } finally {
                stretched.wipe()
            }
        } finally {
            pw.wipe()
        }
    }

    fun createAccount(password: CharArray, securityAnswer: String): RegistrationMaterial {
        val clientSalt = randomBytes(16)
        val vaultKey = randomBytes(32)
        val pk = derivePasswordKeys(password, clientSalt)
        val wrapped = Aead.wrapKey(pk.masterKey, vaultKey)
        pk.masterKey.wipe()

        val recoveryCode = RecoveryCode.generate()
        val recoverySalt = randomBytes(16)
        val (recoveryAuth, recoveryKey) = deriveRecoveryKeys(RecoveryCode.normalise(recoveryCode), securityAnswer, recoverySalt)
        val recoveryWrapped = Aead.wrapKey(recoveryKey, vaultKey)
        recoveryKey.wipe()

        return RegistrationMaterial(clientSalt, params.encode(), pk.authKey, wrapped, recoveryWrapped,
            recoverySalt, recoveryAuth, recoveryCode, vaultKey)
    }

    /** After a successful login: unwrap the Vault Key returned by the server. */
    fun unlockVault(masterKey: ByteArray, wrappedVaultKey: ByteArray): ByteArray =
        Aead.unwrapKey(masterKey, wrappedVaultKey)

    /**
     * Monthly password change: same clientSalt (so the server can block reuse of recent passwords),
     * same Vault Key, new wrapping. Nothing else has to be re-encrypted.
     */
    fun rewrapForNewPassword(newPassword: CharArray, clientSalt: ByteArray, kdf: KdfParams, vaultKey: ByteArray): Pair<ByteArray, ByteArray> {
        val pk = derivePasswordKeys(newPassword, clientSalt, kdf)
        val wrapped = Aead.wrapKey(pk.masterKey, vaultKey)
        pk.masterKey.wipe()
        return pk.authKey to wrapped
    }

    /** Forgot password: the recovery code and security answer unwrap the Vault Key. */
    fun recover(recoveryCode: CharArray, securityAnswer: String, recoverySalt: ByteArray, recoveryWrapped: ByteArray): RecoveredVault {
        val (auth, key) = deriveRecoveryKeys(RecoveryCode.normalise(recoveryCode), securityAnswer, recoverySalt)
        try {
            return RecoveredVault(auth, Aead.unwrapKey(key, recoveryWrapped))
        } catch (e: DecryptionException) {
            auth.wipe()
            throw DecryptionException("Recovery code or security answer is wrong")
        } finally {
            key.wipe()
        }
    }

    private fun deriveRecoveryKeys(normalisedCode: CharArray, answer: String, salt: ByteArray): Pair<ByteArray, ByteArray> {
        val secret = (String(normalisedCode) + "\u0000" + normaliseAnswer(answer)).toCharArray().utf8()
        normalisedCode.wipe()
        try {
            val stretched = Kdf.argon2id(secret, salt, params)
            return try {
                Kdf.hkdf(stretched, "secretvault:recovery-auth:v1") to Kdf.hkdf(stretched, "secretvault:recovery-enc:v1")
            } finally {
                stretched.wipe()
            }
        } finally {
            secret.wipe()
        }
    }

    companion object {
        /** Must match the server's normalisation (trim, lower-case, collapse whitespace). */
        fun normaliseAnswer(answer: String): String =
            answer.trim().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
    }
}
