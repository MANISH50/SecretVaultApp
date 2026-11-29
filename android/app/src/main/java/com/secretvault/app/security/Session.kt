package com.secretvault.app.security

import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.secretvault.core.crypto.wipe
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class LockState { SIGNED_OUT, LOCKED, UNLOCKED }

/**
 * In-memory session. The Vault Key exists only here while unlocked and is zeroed on lock.
 * Registered on ProcessLifecycleOwner: when the app goes to the background for longer than the
 * auto-lock timeout the vault locks and needs the PIN again.
 */
class Session(private val autoLockMillis: () -> Long) : DefaultLifecycleObserver {
    private val _state = MutableStateFlow(LockState.SIGNED_OUT)
    val state: StateFlow<LockState> = _state.asStateFlow()

    @Volatile private var vaultKey: ByteArray? = null
    @Volatile var accessToken: String? = null
    @Volatile var passwordExpired: Boolean = false
    private var backgroundedAt: Long = 0

    fun unlock(key: ByteArray) {
        vaultKey?.wipe()
        vaultKey = key
        _state.value = LockState.UNLOCKED
    }

    /** Returns a copy; callers wipe it after use. */
    fun requireVaultKey(): ByteArray = vaultKey?.copyOf() ?: throw IllegalStateException("Vault is locked")

    fun lock() {
        vaultKey?.wipe()
        vaultKey = null
        if (_state.value == LockState.UNLOCKED) _state.value = LockState.LOCKED
    }

    fun signOut() {
        lock()
        accessToken = null
        passwordExpired = false
        _state.value = LockState.SIGNED_OUT
    }

    fun markLockedOnStart(signedIn: Boolean) {
        _state.value = if (signedIn) LockState.LOCKED else LockState.SIGNED_OUT
    }

    override fun onStop(owner: LifecycleOwner) {
        backgroundedAt = System.currentTimeMillis()
        if (autoLockMillis() == 0L) lock()
    }

    override fun onStart(owner: LifecycleOwner) {
        if (backgroundedAt != 0L && System.currentTimeMillis() - backgroundedAt >= autoLockMillis()) lock()
        backgroundedAt = 0
    }
}
