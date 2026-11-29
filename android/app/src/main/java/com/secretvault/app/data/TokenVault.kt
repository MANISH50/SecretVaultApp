package com.secretvault.app.data

import com.secretvault.app.data.remote.TokenResponse
import com.secretvault.app.data.remote.TokenStore
import com.secretvault.app.security.Session
import com.secretvault.core.pin.HardwareKeyWrapper
import com.secretvault.core.pin.SecureStore

/**
 * Access token: memory only (15-minute lifetime). Refresh token: encrypted with a Keystore key
 * and stored in noBackupFilesDir so it never leaves the device.
 */
class TokenVault(
    private val store: SecureStore,
    private val wrapper: HardwareKeyWrapper,
    private val session: Session,
) : TokenStore {
    override fun accessToken(): String? = session.accessToken

    override fun refreshToken(): String? = store.get(KEY)?.let {
        runCatching { wrapper.unwrap(it).decodeToString() }.getOrNull()
    }

    override fun onTokens(t: TokenResponse) {
        session.accessToken = t.accessToken
        session.passwordExpired = t.passwordExpired
        store.put(KEY, wrapper.wrap(t.refreshToken.toByteArray()))
    }

    override fun onSessionInvalid() {
        clear()
        session.signOut()
    }

    fun hasSession() = store.get(KEY) != null

    fun clear() {
        session.accessToken = null
        store.remove(KEY)
    }

    private companion object { const val KEY = "auth.refresh" }
}
