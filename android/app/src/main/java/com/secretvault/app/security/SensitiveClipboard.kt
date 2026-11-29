package com.secretvault.app.security

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle

/**
 * Copies a secret marked as sensitive (hidden from the clipboard preview on Android 13+ and from
 * keyboard clipboard history) and clears it again after [CLEAR_AFTER_MS] if it is still there.
 */
class SensitiveClipboard(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())

    fun copy(label: String, secret: String) {
        val cm = context.getSystemService(ClipboardManager::class.java)
        val clip = ClipData.newPlainText(label, secret)
        clip.description.extras = PersistableBundle().apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            } else {
                putBoolean("android.content.extra.IS_SENSITIVE", true)
            }
        }
        cm.setPrimaryClip(clip)
        handler.removeCallbacksAndMessages(null)
        handler.postDelayed({
            val current = cm.primaryClip
            if (current != null && current.itemCount > 0 && current.getItemAt(0).text?.toString() == secret) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) cm.clearPrimaryClip()
            }
        }, CLEAR_AFTER_MS)
    }

    companion object {
        const val CLEAR_AFTER_MS = 30_000L
    }
}
