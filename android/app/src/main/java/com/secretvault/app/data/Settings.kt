package com.secretvault.app.data

import android.content.Context

/** Non-secret preferences only. Secrets (tokens, keys) live Keystore-wrapped in FileSecureStore. */
class Settings(context: Context) {
    private val prefs = context.getSharedPreferences("secretvault.settings", Context.MODE_PRIVATE)

    var userId: String?
        get() = prefs.getString("userId", null)
        set(v) = prefs.edit().putString("userId", v).apply()

    var deviceId: String?
        get() = prefs.getString("deviceId", null)
        set(v) = prefs.edit().putString("deviceId", v).apply()

    /** Opt-in: push encrypted entries to Azure SQL for backup and recovery. */
    var cloudSync: Boolean
        get() = prefs.getBoolean("cloudSync", false)
        set(v) = prefs.edit().putBoolean("cloudSync", v).apply()

    /** Server time of the last successful pull (used for incremental sync). */
    var lastSync: String?
        get() = prefs.getString("lastSync", null)
        set(v) = prefs.edit().putString("lastSync", v).apply()

    var lastSyncAtMillis: Long
        get() = prefs.getLong("lastSyncAt", 0)
        set(v) = prefs.edit().putLong("lastSyncAt", v).apply()

    /** 0 = lock immediately when the app leaves the screen. */
    var autoLockSeconds: Int
        get() = prefs.getInt("autoLockSeconds", 60)
        set(v) = prefs.edit().putInt("autoLockSeconds", v).apply()

    fun clear() = prefs.edit().clear().apply()
}
