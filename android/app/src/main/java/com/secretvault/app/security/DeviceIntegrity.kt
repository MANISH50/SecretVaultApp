package com.secretvault.app.security

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Debug
import java.io.File

/**
 * Local, best-effort environment checks (OWASP MASVS-RESILIENCE). These can be bypassed on a
 * fully compromised device, so they warn rather than block. Server-side Play Integrity
 * verification is the stronger control (see docs/SECURITY.md).
 */
object DeviceIntegrity {
    data class Report(val rooted: Boolean, val debuggerAttached: Boolean, val emulator: Boolean, val debuggable: Boolean) {
        val warnings: List<String>
            get() = buildList {
                if (rooted) add("This device appears to be rooted. Other apps may be able to read your data.")
                if (debuggerAttached) add("A debugger is attached to SecretVault.")
                if (debuggable) add("This is a debuggable build. Don't store real secrets in it.")
                if (emulator) add("Running on an emulator.")
            }
    }

    fun check(context: Context): Report = Report(
        rooted = isRooted(),
        debuggerAttached = Debug.isDebuggerConnected() || Debug.waitingForDebugger(),
        emulator = isEmulator(),
        debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0,
    )

    private fun isRooted(): Boolean {
        val suPaths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/su", "/vendor/bin/su",
            "/data/local/su", "/data/local/bin/su", "/data/local/xbin/su", "/system/app/Superuser.apk",
            "/data/adb/magisk", "/sbin/.magisk"
        )
        return Build.TAGS?.contains("test-keys") == true || suPaths.any { File(it).exists() }
    }

    private fun isEmulator(): Boolean =
        Build.FINGERPRINT.startsWith("generic") || Build.FINGERPRINT.contains("emulator") ||
            Build.MODEL.contains("Emulator") || Build.MODEL.contains("Android SDK built for") ||
            Build.HARDWARE.contains("goldfish") || Build.HARDWARE.contains("ranchu") ||
            Build.PRODUCT.contains("sdk")
}
