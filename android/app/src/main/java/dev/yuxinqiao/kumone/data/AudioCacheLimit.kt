package dev.yuxinqiao.kumone.data

import android.content.Context
import android.os.StatFs
import java.io.File

/**
 * 歌曲缓存上限 — Android mirror of iOS AutomaticCacheLimit
 * (Sources/Kite/Core/Storage/AutomaticCacheLimit.swift) plus the
 * oldest-first eviction of iOS AudioCache.enforce.
 *
 * Automatic sizing, verbatim from iOS: a tenth of what the volume could
 * hold for the cache (free space plus what the cache already occupies,
 * so filling the cache never shrinks its own allowance), between 2 GB
 * and 30 GB, and never into the last 1 GB of the disk. One MB is
 * 1_000_000 bytes, same as iOS.
 *
 * The Android song cache is cacheDir/PinelySodaDecrypted (decrypted
 * 汽水 audio; see StorageSpacePage accounting). Downloads live in
 * filesDir/downloads and are never evicted here — iOS caption:
 * 「暂存最近播放的歌曲，不含已下载音乐。」
 */
object AudioCacheLimit {
    const val MINIMUM_MB = 2_000
    const val MAXIMUM_MB = 30_000

    /** Space the cache never eats into, so the device keeps working. */
    const val RESERVE_BYTES: Long = 1_000_000_000L

    /** How long a computed limit is trusted before free space is read again. */
    const val REFRESH_INTERVAL_MS: Long = 600_000L

    const val CACHE_DIR_NAME = "PinelySodaDecrypted"

    fun cacheDir(context: Context): File =
        File(context.applicationContext.cacheDir, CACHE_DIR_NAME)

    /** Pure iOS formula; kept separate so it can be unit-checked as-is. */
    fun automaticMegabytes(freeBytes: Long, cacheBytes: Long): Int {
        // Cache usage is added back so filling the cache never shrinks
        // its own allowance.
        val recoverable = maxOf(0L, freeBytes) + maxOf(0L, cacheBytes)
        val allowance = maxOf(0L, recoverable - RESERVE_BYTES) / 1_000_000L
        val wanted = minOf(
            MAXIMUM_MB.toLong(),
            maxOf(MINIMUM_MB.toLong(), recoverable / 10L / 1_000_000L),
        )
        return minOf(wanted, allowance).toInt()
    }

    fun cacheBytes(context: Context): Long = directorySize(cacheDir(context))

    fun freeBytes(context: Context): Long {
        val path = context.applicationContext.cacheDir.absolutePath
        return runCatching { StatFs(path).availableBytes }.getOrDefault(0L)
    }

    // Last automatic limit computed, so starting a song does not scan
    // the cache every time (iOS SettingsManager.automaticLimit).
    @Volatile
    private var cachedAutomatic: Pair<Int, Long>? = null

    /**
     * The limit the song cache is held to right now, in MB. Manual mode
     * returns the stored size; automatic mode recomputes at most every
     * [REFRESH_INTERVAL_MS] unless [refresh] is set. Blocking file IO —
     * call off the main thread.
     */
    fun effectiveLimitMB(
        context: Context,
        settings: AppSettings,
        refresh: Boolean = false,
    ): Int {
        if (!settings.audioCacheAutomatic) return settings.audioCacheSizeMB
        val now = System.currentTimeMillis()
        val known = cachedAutomatic
        if (!refresh && known != null && now - known.second < REFRESH_INTERVAL_MS) {
            return known.first
        }
        val megabytes = automaticMegabytes(
            freeBytes = freeBytes(context),
            cacheBytes = cacheBytes(context),
        )
        cachedAutomatic = megabytes to now
        return megabytes
    }

    /**
     * Delete oldest cache files (by last-modified, iOS AudioCache order)
     * until the cache fits [limitMB]. Returns bytes freed. Blocking IO —
     * call off the main thread. A limit of 0 (disk nearly full, reserve
     * already eaten) clears the cache entirely, matching iOS where the
     * allowance can legitimately compute to zero.
     */
    fun enforce(context: Context, limitMB: Int): Long {
        val dir = cacheDir(context)
        if (!dir.exists()) return 0L
        val files = dir.walkTopDown()
            .filter { it.isFile }
            .map { it to it.length() }
            .toList()
        var total = files.sumOf { it.second }
        val maximumBytes = limitMB.toLong() * 1_000_000L
        if (total <= maximumBytes) return 0L
        var freed = 0L
        // Oldest first; ties broken by path so eviction is deterministic.
        val oldestFirst = files.sortedWith(
            compareBy<Pair<File, Long>> { it.first.lastModified() }
                .thenBy { it.first.absolutePath },
        )
        for ((file, bytes) in oldestFirst) {
            if (total <= maximumBytes) break
            if (file.delete()) {
                total -= bytes
                freed += bytes
            }
        }
        // Drop directories left empty by eviction (keep the cache root).
        dir.walkBottomUp()
            .filter { it.isDirectory && it != dir }
            .forEach { it.delete() }
        return freed
    }

    /**
     * Full iOS StorageSpaceView cycle: resolve the effective limit for
     * the current settings and enforce it. No-op when the song cache is
     * switched off. Returns the effective limit MB (for the
     * 「自动（X）」label), or null when the cache is off.
     * Blocking IO — call off the main thread.
     */
    fun enforceCurrentLimit(
        context: Context,
        settings: AppSettings,
        refresh: Boolean = false,
    ): Int? {
        if (!settings.enableAudioCache) return null
        val limit = effectiveLimitMB(context, settings, refresh)
        enforce(context, limit)
        return limit
    }

    private fun directorySize(file: File): Long {
        if (!file.exists()) return 0L
        if (file.isFile) return file.length()
        return file.listFiles()?.sumOf { directorySize(it) } ?: 0L
    }
}
