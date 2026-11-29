package com.secretvault.core.model

/** Retention rule shared by phone storage and server: keep only the newest N previous versions. */
object VersionHistory {
    const val MAX_OLD_VERSIONS = 3

    /** Given the version numbers currently in history, returns those that must be deleted. */
    fun versionsToPrune(versions: Collection<Int>, max: Int = MAX_OLD_VERSIONS): List<Int> =
        versions.sortedDescending().drop(max)
}
