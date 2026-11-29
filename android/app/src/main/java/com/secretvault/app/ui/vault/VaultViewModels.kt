package com.secretvault.app.ui.vault

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.secretvault.app.AppContainer
import com.secretvault.app.data.EntrySummary
import com.secretvault.app.data.HistoricVersion
import com.secretvault.app.data.remote.DeviceDto
import com.secretvault.app.ui.auth.userMessage
import com.secretvault.core.model.SecretEntry
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.util.UUID

class VaultListViewModel(private val c: AppContainer) : ViewModel() {
    val query = MutableStateFlow("")
    val entries: StateFlow<List<EntrySummary>> = c.vault.observeEntries()
        .combine(query) { list, q ->
            if (q.isBlank()) list else list.filter { it.title.contains(q, true) || it.username.contains(q, true) }
        }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    private val _message = MutableStateFlow<String?>(null)
    val message = _message.asStateFlow()
    private val _syncing = MutableStateFlow(false)
    val syncing = _syncing.asStateFlow()
    private val _daysLeft = MutableStateFlow<Int?>(null)
    val passwordDaysLeft = _daysLeft.asStateFlow()

    val cloudSync get() = c.settings.cloudSync

    init {
        viewModelScope.launch { _daysLeft.value = c.auth.daysUntilPasswordExpiry() }
        if (c.settings.cloudSync) sync()
    }

    fun sync() {
        if (_syncing.value) return
        _syncing.value = true
        viewModelScope.launch {
            _message.value = try {
                val r = c.vault.sync()
                "Synced: ${r.pushed} sent, ${r.pulled} received."
            } catch (e: Exception) {
                e.userMessage()
            }
            _syncing.value = false
        }
    }

    fun lock() = c.session.lock()
    fun consumeMessage() { _message.value = null }
}

data class EntryUiState(
    val loading: Boolean = true,
    val entry: SecretEntry? = null,
    val history: List<HistoricVersion> = emptyList(),
    val error: String? = null,
    val saved: Boolean = false,
    val deleted: Boolean = false,
)

/** Detail, edit and history screens for a single entry. */
class EntryViewModel(private val c: AppContainer, private val id: UUID?) : ViewModel() {
    private val _state = MutableStateFlow(EntryUiState(loading = id != null))
    val state: StateFlow<EntryUiState> = _state.asStateFlow()

    init { reload() }

    fun reload() {
        if (id == null) return
        viewModelScope.launch {
            try {
                val entry = c.vault.get(id)
                val history = c.vault.history(id)
                _state.update { it.copy(loading = false, entry = entry, history = history) }
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e.userMessage()) }
            }
        }
    }

    fun save(entry: SecretEntry) = act {
        require(entry.title.isNotBlank()) { "Give the entry a title." }
        c.vault.save(id, entry)
        _state.update { it.copy(saved = true) }
    }

    fun delete() = act {
        c.vault.delete(id!!)
        _state.update { it.copy(deleted = true) }
    }

    fun restore(version: Int) = act {
        c.vault.restore(id!!, version)
        reload()
    }

    fun copy(label: String, value: String) = c.clipboard.copy(label, value)

    private fun act(block: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                block()
            } catch (e: Exception) {
                _state.update { it.copy(error = e.userMessage()) }
            }
        }
    }
}

data class SettingsUiState(
    val cloudSync: Boolean,
    val autoLockSeconds: Int,
    val lastSyncAt: Long,
    val devices: List<DeviceDto> = emptyList(),
    val busy: Boolean = false,
    val message: String? = null,
)

class SettingsViewModel(private val c: AppContainer) : ViewModel() {
    private val _state = MutableStateFlow(SettingsUiState(c.settings.cloudSync, c.settings.autoLockSeconds, c.settings.lastSyncAtMillis))
    val state = _state.asStateFlow()
    val integrityWarnings = c.integrity.warnings
    val userId = c.settings.userId.orEmpty()

    init { loadDevices() }

    fun setCloudSync(enabled: Boolean) = work {
        c.vault.setCloudSync(enabled)
        _state.update { it.copy(cloudSync = enabled, lastSyncAt = c.settings.lastSyncAtMillis,
            message = if (enabled) "Cloud backup is on. Your entries were encrypted on this phone before upload." else "Cloud backup is off.") }
    }

    fun setAutoLock(seconds: Int) {
        c.settings.autoLockSeconds = seconds
        _state.update { it.copy(autoLockSeconds = seconds) }
    }

    fun loadDevices() = work {
        val list = c.api.call { devices() }
        _state.update { it.copy(devices = list) }
    }

    fun revoke(id: String) = work {
        c.api.call { revokeDevice(id) }
        val list = c.api.call { devices() }
        _state.update { it.copy(devices = list, message = "Device removed.") }
    }

    fun signOut() = work { c.auth.signOut() }
    fun lock() = c.session.lock()

    private fun work(block: suspend () -> Unit) {
        _state.update { it.copy(busy = true, message = null) }
        viewModelScope.launch {
            try {
                block()
            } catch (e: Exception) {
                _state.update { it.copy(message = e.userMessage()) }
            }
            _state.update { it.copy(busy = false) }
        }
    }
}
