package com.secretvault.core.model

/**
 * Secrets are always rendered masked until the user explicitly reveals them. The mask has a fixed
 * length so it doesn't leak how long the password is.
 */
object Masking {
    const val MASK = "••••••••"
    const val AUTO_HIDE_MILLIS = 30_000L

    fun display(value: String, revealed: Boolean): String = if (revealed || value.isEmpty()) value else MASK
}
