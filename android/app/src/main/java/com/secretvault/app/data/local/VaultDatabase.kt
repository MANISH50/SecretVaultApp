package com.secretvault.app.data.local

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Transaction
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow
import net.zetetic.database.sqlcipher.SupportOpenHelperFactory

/**
 * Current version of an entry. [payload] is AES-256-GCM ciphertext under the Vault Key, and the
 * whole database file is additionally encrypted by SQLCipher with a Keystore-protected passphrase.
 */
@Entity(tableName = "items")
data class LocalItem(
    @PrimaryKey val id: String,
    val version: Int,
    /** Version on the server; 0 = never uploaded. */
    val serverVersion: Int,
    val payload: ByteArray,
    val updatedAt: Long,
    val deleted: Boolean = false,
    /** Has local changes not yet pushed to the cloud. */
    val dirty: Boolean = false,
)

/** Previous versions of an entry; at most VersionHistory.MAX_OLD_VERSIONS are kept per item. */
@Entity(tableName = "item_versions", indices = [Index(value = ["itemId", "version"], unique = true)])
data class LocalVersion(
    @PrimaryKey(autoGenerate = true) val rowId: Long = 0,
    val itemId: String,
    val version: Int,
    val payload: ByteArray,
    val createdAt: Long,
)

@Dao
interface VaultDao {
    @Query("SELECT * FROM items WHERE deleted = 0 ORDER BY updatedAt DESC")
    fun observeItems(): Flow<List<LocalItem>>

    @Query("SELECT * FROM items WHERE id = :id")
    suspend fun get(id: String): LocalItem?

    @Query("SELECT * FROM items")
    suspend fun allItems(): List<LocalItem>

    @Query("SELECT * FROM items WHERE dirty = 1")
    suspend fun dirtyItems(): List<LocalItem>

    @Upsert
    suspend fun upsert(item: LocalItem)

    @Upsert
    suspend fun upsertVersion(v: LocalVersion)

    @Query("SELECT * FROM item_versions WHERE itemId = :itemId ORDER BY version DESC")
    suspend fun versions(itemId: String): List<LocalVersion>

    @Query(
        """DELETE FROM item_versions WHERE itemId = :itemId AND version NOT IN
           (SELECT version FROM item_versions WHERE itemId = :itemId ORDER BY version DESC LIMIT :keep)"""
    )
    suspend fun pruneVersions(itemId: String, keep: Int)

    @Query("DELETE FROM items WHERE id = :id")
    suspend fun deleteItem(id: String)

    @Query("DELETE FROM item_versions WHERE itemId = :id")
    suspend fun deleteVersions(id: String)

    @Transaction
    suspend fun hardDelete(id: String) {
        deleteVersions(id)
        deleteItem(id)
    }

    /** Saves a new current version, moving the previous one into history and pruning old history. */
    @Transaction
    suspend fun saveNewVersion(previous: LocalItem?, next: LocalItem, keep: Int) {
        if (previous != null && !previous.deleted) {
            upsertVersion(LocalVersion(itemId = previous.id, version = previous.version,
                payload = previous.payload, createdAt = previous.updatedAt))
        }
        upsert(next)
        pruneVersions(next.id, keep)
    }

    @Query("DELETE FROM items")
    suspend fun clearItems()

    @Query("DELETE FROM item_versions")
    suspend fun clearVersions()
}

@Database(entities = [LocalItem::class, LocalVersion::class], version = 1, exportSchema = true)
abstract class VaultDatabase : RoomDatabase() {
    abstract fun dao(): VaultDao

    companion object {
        fun open(context: Context, passphrase: ByteArray): VaultDatabase {
            System.loadLibrary("sqlcipher")
            return Room.databaseBuilder(context, VaultDatabase::class.java, "vault.db")
                .openHelperFactory(SupportOpenHelperFactory(passphrase))
                .build()
        }
    }
}
