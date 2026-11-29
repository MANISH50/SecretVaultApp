package com.secretvault.app.data

import android.os.Build
import com.secretvault.app.data.remote.ApiClient
import com.secretvault.app.data.remote.ChangePasswordRequest
import com.secretvault.app.data.remote.DeviceProofRequest
import com.secretvault.app.data.remote.EnrollDeviceRequest
import com.secretvault.app.data.remote.ForgotCompleteRequest
import com.secretvault.app.data.remote.ForgotStartRequest
import com.secretvault.app.data.remote.LoginRequest
import com.secretvault.app.data.remote.LoginStep2Response
import com.secretvault.app.data.remote.PreLoginRequest
import com.secretvault.app.data.remote.RefreshRequest
import com.secretvault.app.data.remote.RegisterRequest
import com.secretvault.app.data.remote.SecurityAnswerRequest
import com.secretvault.app.data.remote.TokenResponse
import com.secretvault.app.security.KeystoreManager
import com.secretvault.app.security.Session
import com.secretvault.core.crypto.AccountCrypto
import com.secretvault.core.crypto.KdfParams
import com.secretvault.core.crypto.b64
import com.secretvault.core.crypto.unb64
import com.secretvault.core.crypto.wipe
import com.secretvault.core.pin.PinPolicy
import com.secretvault.core.pin.PinVault
import com.secretvault.core.policy.PasswordPolicy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.nio.charset.StandardCharsets

/** State carried between the three login steps. Holds key material only in memory. */
class LoginContext internal constructor(val userId: String) {
    internal var authKey: ByteArray? = null
    internal var masterKey: ByteArray? = null
    internal var mfaToken: String? = null
    var securityQuestion: String = ""
        internal set
    internal var step2: LoginStep2Response? = null

    fun wipe() {
        authKey?.wipe()
        masterKey?.wipe()
        authKey = null
        masterKey = null
    }
}

class AuthRepository(
    private val client: ApiClient,
    private val keystore: KeystoreManager,
    private val pinVault: PinVault,
    private val tokens: TokenVault,
    private val settings: Settings,
    private val session: Session,
    private val onAccountChanged: suspend () -> Unit,
) {
    private val crypto = AccountCrypto(KdfParams.MASTER)

    // ------------------------------------------------------------------ registration

    /** Creates the account and enrolls this phone. Returns the recovery code to show once. */
    suspend fun register(userId: String, password: CharArray, question: String, answer: String, pin: CharArray): CharArray {
        PasswordPolicy.problems(password, userId).firstOrNull()?.let { throw IllegalArgumentException("Password: $it") }
        PinPolicy.validate(pin)?.let { throw IllegalArgumentException(it) }
        require(AccountCrypto.normaliseAnswer(answer).length >= 3) { "Security answer is too short." }

        val material = withContext(Dispatchers.Default) { crypto.createAccount(password, answer) }
        try {
            keystore.deleteDeviceKey()
            val response = client.call {
                register(RegisterRequest(
                    userId = userId.trim().lowercase(),
                    authKey = material.authKey.b64(),
                    clientSalt = material.clientSalt.b64(),
                    kdfParams = material.kdfParams,
                    wrappedVaultKey = material.wrappedVaultKey.b64(),
                    recoveryWrappedVaultKey = material.recoveryWrappedVaultKey.b64(),
                    recoverySalt = material.recoverySalt.b64(),
                    recoveryAuthKey = material.recoveryAuthKey.b64(),
                    securityQuestion = question.trim(),
                    securityAnswer = answer,
                    deviceName = deviceName(),
                    devicePublicKey = keystore.devicePublicKey().b64(),
                ))
            }
            if (settings.userId != null && settings.userId != userId.trim().lowercase()) onAccountChanged()
            withContext(Dispatchers.Default) {
                pinVault.wipe()
                pinVault.setUp(pin, material.vaultKey)
            }
            settings.userId = userId.trim().lowercase()
            settings.deviceId = response.deviceId
            return material.recoveryCode
        } finally {
            material.authKey.wipe()
            material.recoveryAuthKey.wipe()
            material.vaultKey.wipe()
            pin.wipe()
        }
    }

    // ------------------------------------------------------------------ login: step 1, 2, 3

    suspend fun loginWithPassword(userId: String, password: CharArray): LoginContext {
        val ctx = LoginContext(userId.trim().lowercase())
        val pre = client.call { preLogin(PreLoginRequest(ctx.userId)) }
        val keys = withContext(Dispatchers.Default) {
            crypto.derivePasswordKeys(password, pre.clientSalt.unb64(), KdfParams.decode(pre.kdfParams))
        }
        password.wipe()
        ctx.authKey = keys.authKey
        ctx.masterKey = keys.masterKey
        try {
            val r = client.call { login(LoginRequest(ctx.userId, keys.authKey.b64())) }
            ctx.mfaToken = r.mfaToken
            ctx.securityQuestion = r.securityQuestion
            return ctx
        } catch (e: Exception) {
            ctx.wipe()
            throw e
        }
    }

    suspend fun answerSecurityQuestion(ctx: LoginContext, answer: String) {
        val r = client.call { securityAnswer(SecurityAnswerRequest(ctx.mfaToken!!, answer)) }
        ctx.step2 = r
        ctx.mfaToken = r.mfaToken
    }

    /** True if this phone already holds the PIN and device key for this user. */
    fun isDeviceEnrolled(userId: String): Boolean =
        settings.userId == userId.trim().lowercase() && settings.deviceId != null &&
            pinVault.isSetUp && keystore.hasDeviceKey()

    /** Step 3 on an enrolled phone: PIN unlocks locally, then the device key proves it to the server. */
    suspend fun completeWithPin(ctx: LoginContext, pin: CharArray): TokenResponse {
        val localKey = withContext(Dispatchers.Default) { pinVault.unlock(pin) } // throws WrongPin / LockedOut
        pin.wipe()
        try {
            val s2 = ctx.step2!!
            val sig = keystore.signWithDeviceKey(deviceMessage(s2))
            val t = client.call { deviceProof(DeviceProofRequest(s2.mfaToken, settings.deviceId!!, sig.b64())) }
            finishLogin(ctx, t)
            return t
        } finally {
            localKey.wipe()
        }
    }

    /** Step 3 on a new phone (or after PIN lockout): enroll a new device key and set a new PIN. */
    suspend fun enrollWithNewPin(ctx: LoginContext, pin: CharArray): TokenResponse {
        PinPolicy.validate(pin)?.let { throw IllegalArgumentException(it) }
        val s2 = ctx.step2!!
        keystore.deleteDeviceKey()
        val publicKey = keystore.devicePublicKey()
        val sig = keystore.signWithDeviceKey(deviceMessage(s2))
        val t = client.call { enrollDevice(EnrollDeviceRequest(s2.mfaToken, deviceName(), publicKey.b64(), sig.b64())) }
        if (settings.userId != null && settings.userId != ctx.userId) onAccountChanged()
        settings.userId = ctx.userId
        settings.deviceId = t.deviceId
        val vaultKey = crypto.unlockVault(ctx.masterKey!!, t.keys.wrappedVaultKey.unb64())
        try {
            withContext(Dispatchers.Default) {
                pinVault.wipe()
                pinVault.setUp(pin, vaultKey)
            }
        } finally {
            vaultKey.wipe()
            pin.wipe()
        }
        finishLogin(ctx, t)
        return t
    }

    private fun finishLogin(ctx: LoginContext, t: TokenResponse) {
        tokens.onTokens(t)
        session.passwordExpired = t.passwordExpired
        // The server's wrapped key + the master password is the source of truth for the Vault Key.
        session.unlock(crypto.unlockVault(ctx.masterKey!!, t.keys.wrappedVaultKey.unb64()))
        ctx.wipe()
    }

    private fun deviceMessage(s2: LoginStep2Response): ByteArray {
        // Must match server Security/DeviceSignature.MessageFor: context || challengeId("N") || nonce
        val ctx = "secretvault:mfa-device:v1:".toByteArray(StandardCharsets.US_ASCII)
        val id = s2.challengeId.replace("-", "").lowercase().toByteArray(StandardCharsets.US_ASCII)
        return ctx + id + s2.deviceNonce.unb64()
    }

    // ------------------------------------------------------------------ PIN re-unlock (after auto-lock)

    suspend fun unlockWithPin(pin: CharArray) {
        val key = withContext(Dispatchers.Default) { pinVault.unlock(pin) }
        pin.wipe()
        session.unlock(key)
    }

    val pinAttemptsLeft: Int get() = pinVault.attemptsLeft()

    // ------------------------------------------------------------------ password lifecycle

    suspend fun changePassword(current: CharArray, new: CharArray) {
        val userId = settings.userId ?: error("Not signed in")
        PasswordPolicy.problems(new, userId).firstOrNull()?.let { throw IllegalArgumentException("New password: $it") }
        val pre = client.call { preLogin(PreLoginRequest(userId)) }
        val salt = pre.clientSalt.unb64()
        val kdf = KdfParams.decode(pre.kdfParams)
        val vaultKey = session.requireVaultKey()
        val (currentKeys, rewrap) = withContext(Dispatchers.Default) {
            crypto.derivePasswordKeys(current, salt, kdf) to crypto.rewrapForNewPassword(new, salt, kdf, vaultKey)
        }
        current.wipe(); new.wipe(); vaultKey.wipe()
        try {
            val t = client.call {
                changePassword(ChangePasswordRequest(currentKeys.authKey.b64(), rewrap.first.b64(), rewrap.second.b64()))
            }
            tokens.onTokens(t)
            session.passwordExpired = false
        } finally {
            currentKeys.wipe()
            rewrap.first.wipe()
        }
    }

    /** Forgot password: security answer + recovery code -> new master password. Requires a normal login afterwards. */
    suspend fun resetForgottenPassword(userId: String, answer: String, recoveryCode: CharArray, newPassword: CharArray) {
        val uid = userId.trim().lowercase()
        PasswordPolicy.problems(newPassword, uid).firstOrNull()?.let { throw IllegalArgumentException("New password: $it") }
        val start = client.call { forgotStart(ForgotStartRequest(uid, answer)) }
        val recovered = withContext(Dispatchers.Default) {
            crypto.recover(recoveryCode, answer, start.recoverySalt.unb64(), start.recoveryWrappedVaultKey.unb64())
        }
        recoveryCode.wipe()
        try {
            val (newAuth, newWrapped) = withContext(Dispatchers.Default) {
                crypto.rewrapForNewPassword(newPassword, start.clientSalt.unb64(), KdfParams.decode(start.kdfParams), recovered.vaultKey)
            }
            client.call {
                forgotComplete(ForgotCompleteRequest(start.resetToken, recovered.recoveryAuthKey.b64(), newAuth.b64(), newWrapped.b64()))
            }
            newAuth.wipe()
        } finally {
            recovered.vaultKey.wipe()
            recovered.recoveryAuthKey.wipe()
            newPassword.wipe()
        }
    }

    suspend fun daysUntilPasswordExpiry(): Int? = runCatching { client.call { account() }.daysUntilExpiry }.getOrNull()

    suspend fun signOut() {
        tokens.refreshToken()?.let { rt -> runCatching { client.call { logout(RefreshRequest(rt)) } } }
        tokens.clear()
        session.signOut()
    }

    private fun deviceName() = "${Build.MANUFACTURER} ${Build.MODEL}".take(100)
}
