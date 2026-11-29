package com.secretvault.app.security

import android.content.Context
import android.util.AtomicFile
import com.secretvault.core.pin.SecureStore
import java.io.File
import java.security.MessageDigest

/**
 * Stores small, already-encrypted blobs in app-private storage under noBackupFilesDir
 * (never included in backups). File names are hashed so key names aren't visible on disk.
 */
class FileSecureStore(context: Context) : SecureStore {
    private val dir = File(context.noBackupFilesDir, "secure").apply { mkdirs() }

    private fun file(key: String): AtomicFile {
        val name = MessageDigest.getInstance("SHA-256").digest(key.toByteArray())
            .joinToString("") { "%02x".format(it) }
        return AtomicFile(File(dir, name))
    }

    override fun get(key: String): ByteArray? {
        val f = file(key)
        return if (f.baseFile.exists()) f.readFully() else null
    }

    override fun put(key: String, value: ByteArray) {
        val f = file(key)
        val out = f.startWrite()
        try {
            out.write(value)
            f.finishWrite(out)
        } catch (e: Exception) {
            f.failWrite(out)
            throw e
        }
    }

    override fun remove(key: String) {
        file(key).delete()
    }

    fun clear() {
        dir.listFiles()?.forEach { it.delete() }
    }
}
