package com.secretvault.app.data

import com.secretvault.app.data.local.LocalItem
import com.secretvault.app.data.local.LocalVersion
import com.secretvault.app.data.local.VaultDao
import com.secretvault.app.data.remote.ApiClient
import com.secretvault.app.data.remote.ApiException
import com.secretvault.app.data.remote.PutVaultItemRequest
import com.secretvault.app.security.Session
import com.secretvault.core.crypto.b64
import com.secretvault.core.crypto.unb64
import com.secretvault.core.crypto.wipe
import com.secretvault.core.model.EntryCodec
import com.secretvault.core.model.EntryType
import com.secretvault.core.model.SecretEntry
import com.secretvault.core.model.VersionHistory
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID

data class EntrySummary(val id: UUID, val title: String, val username: String, val type: EntryType, val updatedAt: Long)
data class HistoricVersion(val version: Int, val savedAt: Long, val entry: SecretEntry)

/**
 * Local-first vault. Entries are always stored encrypted on the phone and keep their last
 * [VersionHistory.MAX_OLD_VERSIONS] versions locally. When cloud sync is on, encrypted entries are
 * also pushed to the API / Azure SQL (which keeps its own 3-version history).
 */
class VaultRepository(
    private val dao: VaultDao,
    private val client: ApiClient,
    private val session: Session,
    private val settings: Settings,
) {
    private val syncLock = Mutex()

    fun observeEntries(): Flow<List<EntrySummary>> =
        dao.observeItems().combine(session.state) { items, _ ->
            val key = runCatching { session.requireVaultKey() }.getOrNull() ?: return@combine emptyList()
            try {
                items.mapNotNull { item ->
                    val id = UUID.fromString(item.id)
                    runCatching { EntryCodec.decrypt(key, id, item.payload) }.getOrNull()?.let {
                        EntrySummary(id, it.title, it.username, it.type, item.updatedAt)
                    }
                }
            } finally {
                key.wipe()
            }
        }.flowOn(Dispatchers.Default)

    suspend fun get(id: UUID): SecretEntry? {
        val item = dao.get(id.toString())?.takeIf { !it.deleted } ?: return null
        return withKey { EntryCodec.decrypt(it, id, item.payload) }
    }

    /** Creates or updates an entry. The previous version goes to history; history beyond 3 is deleted. */
    suspend fun save(id: UUID?, entry: SecretEntry): UUID {
        val itemId = id ?: UUID.randomUUID()
        val payload = withKey { EntryCodec.encrypt(it, itemId, entry.copy(modifiedAt = System.currentTimeMillis())) }
        val previous = dao.get(itemId.toString())
        val next = LocalItem(
            id = itemId.toString(),
            version = (previous?.version ?: 0) + 1,
            serverVersion = previous?.serverVersion ?: 0,
            payload = payload,
            updatedAt = System.currentTimeMillis(),
            dirty = settings.cloudSync,
        )
        dao.saveNewVersion(previous, next, VersionHistory.MAX_OLD_VERSIONS)
        if (settings.cloudSync) runCatching { sync() }
        return itemId
    }

    suspend fun delete(id: UUID) {
        val item = dao.get(id.toString()) ?: return
        if (settings.cloudSync && item.serverVersion > 0) {
            dao.upsert(item.copy(deleted = true, dirty = true, updatedAt = System.currentTimeMillis()))
            runCatching { sync() }
        } else {
            dao.hardDelete(id.toString())
        }
    }

    suspend fun history(id: UUID): List<HistoricVersion> = withKey { key ->
        dao.versions(id.toString()).mapNotNull { v ->
            runCatching { HistoricVersion(v.version, v.createdAt, EntryCodec.decrypt(key, id, v.payload)) }.getOrNull()
        }
    }

    /** Restoring saves the old content as a new current version (so nothing is lost). */
    suspend fun restore(id: UUID, version: Int) {
        val old = history(id).firstOrNull { it.version == version } ?: return
        save(id, old.entry)
    }

    // ------------------------------------------------------------------ cloud sync

    suspend fun setCloudSync(enabled: Boolean) {
        settings.cloudSync = enabled
        if (!enabled) return
        // First time: upload everything that has never been on the server.
        settings.lastSync = null
        sync(markAllLocal = true)
    }

    data class SyncResult(val pushed: Int, val pulled: Int)

    suspend fun sync(markAllLocal: Boolean = false): SyncResult = syncLock.withLock {
        if (!settings.cloudSync) return SyncResult(0, 0)
        var pushed = 0
        var pulled = 0

        // A tombstone older than the server's 30-day purge may be gone: do a full pull then.
        if (System.currentTimeMillis() - settings.lastSyncAtMillis > 25L * 24 * 3600 * 1000) settings.lastSync = null

        // ---- pull (server -> phone) first, so local edits are pushed on top of the latest server version
        val delta = client.call { items(settings.lastSync) }
        for (remote in delta.items) {
            val local = dao.get(remote.id)
            when {
                remote.isDeleted -> if (local != null && !local.dirty) dao.hardDelete(remote.id)
                local == null -> {
                    dao.upsert(LocalItem(remote.id, remote.version, remote.version, remote.payload!!.unb64(), System.currentTimeMillis()))
                    // New on this phone (e.g. restoring onto a new device): bring the server's history too.
                    client.call { versions(remote.id) }.forEach { v ->
                        dao.upsertVersion(LocalVersion(itemId = v.itemId, version = v.version, payload = v.payload.unb64(),
                            createdAt = System.currentTimeMillis()))
                    }
                    dao.pruneVersions(remote.id, VersionHistory.MAX_OLD_VERSIONS)
                    pulled++
                }
                remote.version > local.serverVersion && !local.dirty -> {
                    dao.saveNewVersion(local, local.copy(version = local.version + 1, serverVersion = remote.version,
                        payload = remote.payload!!.unb64(), updatedAt = System.currentTimeMillis()), VersionHistory.MAX_OLD_VERSIONS)
                    pulled++
                }
            }
        }

        // ---- push (phone -> server)
        val toPush = if (markAllLocal) dao.dirtyItems() + allNeverUploaded() else dao.dirtyItems()
        for (pending in toPush.distinctBy { it.id }) {
            if (pending.deleted) {
                try {
                    client.call { delete(pending.id, pending.serverVersion) }
                } catch (e: ApiException) {
                    when (e.status) {
                        404 -> Unit // already gone on the server
                        409 -> {    // changed elsewhere since our last sync: delete the latest version
                            val latest = client.call { this.item(pending.id) }.version
                            client.call { delete(pending.id, latest) }
                        }
                        else -> throw e
                    }
                }
                dao.hardDelete(pending.id)
            } else {
                val result = try {
                    client.call { put(pending.id, PutVaultItemRequest(pending.serverVersion, pending.payload.b64())) }
                } catch (e: ApiException) {
                    if (e.status != 409) throw e
                    // Someone changed it elsewhere: this phone's edit wins, and the server keeps the
                    // other version in its history, so nothing is lost.
                    val serverVersion = runCatching { client.call { this.item(pending.id) }.version }.getOrDefault(0)
                    client.call { put(pending.id, PutVaultItemRequest(serverVersion, pending.payload.b64())) }
                }
                dao.upsert(pending.copy(serverVersion = result.version, dirty = false))
            }
            pushed++
        }

        settings.lastSync = delta.serverTime
        settings.lastSyncAtMillis = System.currentTimeMillis()
        SyncResult(pushed, pulled)
    }

    private suspend fun allNeverUploaded(): List<LocalItem> =
        dao.allItems().filter { it.serverVersion == 0 && !it.deleted }

    suspend fun clearLocal() {
        dao.clearVersions()
        dao.clearItems()
        settings.lastSync = null
    }

    private inline fun <T> withKey(block: (ByteArray) -> T): T {
        val key = session.requireVaultKey()
        try {
            return block(key)
        } finally {
            key.wipe()
        }
    }
}
