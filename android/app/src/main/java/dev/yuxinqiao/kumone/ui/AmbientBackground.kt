package dev.yuxinqiao.kumone.ui

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext
import dev.yuxinqiao.kumone.data.AppSettings
import dev.yuxinqiao.kumone.ui.pages.LibraryData
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * 主界面环境色 — Android consumption of iOS MainWindowAmbientBackground
 * (Sources/Kite/Features/Shared/MainWindowAmbientBackground.swift) and
 * the 设置 → 主界面环境色 / 背景色强度 rows.
 *
 * iOS layers a primary→secondary artwork gradient over the whole tab
 * interface at gradient opacity (dark 0.14 / light 0.08, × intensity
 * 50%–150%). Android pages paint opaque `colorScheme.background`, so
 * the theme instead dyes that background colour itself toward the
 * current artwork's primary colour by the same opacity; switching the
 * setting off restores the exact default background. Cards/surfaces
 * and the player page (own background) stay untinted.
 *
 * Wiring: none required. The switch and slider are observed live via
 * the settings SharedPreferences (the settings page writes them), and
 * the artwork comes from the head of RecentPlaysStore, which
 * PinelyApp records on every track start. For the exact current track
 * (e.g. a restored queue before anything plays) the integrator may
 * additionally set [MainWindowAmbientState.coverUrl] from PinelyApp:
 *
 *     LaunchedEffect(engine.currentTrack?.coverUrl) {
 *         MainWindowAmbientState.coverUrl = engine.currentTrack?.coverUrl
 *     }
 *
 * A non-null holder value wins over the recent-plays head.
 */
object MainWindowAmbientState {
    var coverUrl: String? by mutableStateOf(null)
}

/** iOS MainWindowAmbientOpacity.gradient, verbatim. */
private fun ambientGradientOpacity(isDark: Boolean, intensity: Float): Float =
    (if (isDark) 0.14f else 0.08f) * intensity

/**
 * The main-window background colour for the current theme: [base]
 * dyed by the playing artwork when 主界面环境色 is on, [base] itself
 * when off or no artwork is known. Colour changes cross-fade over
 * 0.6s, matching the iOS overlay animation.
 */
@Composable
fun rememberAmbientBackgroundColor(base: Color, darkTheme: Boolean): Color {
    val context = LocalContext.current

    // Live switch + intensity from the settings prefs. A separate
    // AppSettings instance would not observe the settings page's
    // writes, so listen to the prefs file directly.
    val prefs = remember {
        context.applicationContext.getSharedPreferences(
            AppSettings.PREFS_NAME,
            Context.MODE_PRIVATE,
        )
    }
    var enabled by remember {
        mutableStateOf(prefs.getBoolean(AppSettings.KEY_AMBIENT_BG, true))
    }
    var intensity by remember {
        mutableFloatStateOf(
            prefs.getFloat(AppSettings.KEY_AMBIENT_INTENSITY, 1f)
                .coerceIn(0.5f, 1.5f),
        )
    }
    DisposableEffect(prefs) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            when (key) {
                AppSettings.KEY_AMBIENT_BG ->
                    enabled = prefs.getBoolean(AppSettings.KEY_AMBIENT_BG, true)
                AppSettings.KEY_AMBIENT_INTENSITY ->
                    intensity = prefs.getFloat(AppSettings.KEY_AMBIENT_INTENSITY, 1f)
                        .coerceIn(0.5f, 1.5f)
            }
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    // Current artwork: explicit holder first, else the most recent
    // play (recorded at track start, so it tracks playback).
    val recentStore = remember { LibraryData.recent(context) }
    var recentCoverUrl by remember {
        mutableStateOf(recentStore.entries.value.firstOrNull()?.track?.coverUrl)
    }
    LaunchedEffect(recentStore) {
        recentStore.entries.collect { entries ->
            recentCoverUrl = entries.firstOrNull()?.track?.coverUrl
        }
    }
    val coverUrl = MainWindowAmbientState.coverUrl ?: recentCoverUrl

    var artworkPrimary by remember { mutableStateOf<Color?>(null) }
    LaunchedEffect(coverUrl, enabled) {
        // iOS setArtworkNeeded(false): no extraction work while off.
        if (!enabled) return@LaunchedEffect
        val url = coverUrl?.takeIf { it.isNotBlank() } ?: run {
            artworkPrimary = null
            return@LaunchedEffect
        }
        ambientColorCache[url]?.let {
            artworkPrimary = it
            return@LaunchedEffect
        }
        val extracted = withContext(Dispatchers.IO) { extractArtworkPrimary(url) }
        if (extracted != null) {
            if (ambientColorCache.size > 200) ambientColorCache.clear()
            ambientColorCache[url] = extracted
            artworkPrimary = extracted
        }
    }

    val primary = artworkPrimary
    val target = if (enabled && primary != null) {
        lerp(base, primary, ambientGradientOpacity(darkTheme, intensity))
    } else {
        base
    }
    val animated by animateColorAsState(
        targetValue = target,
        animationSpec = tween(durationMillis = 600),
        label = "mainWindowAmbientBackground",
    )
    return animated
}

// ---------------------------------------------------------------------------
// Artwork colour extraction (same sampling/weighting as the player page's
// ArtworkPalette port: 10x10 sample, saturation-weighted circular mean hue,
// primary brightness clamped 0.32..0.5). Kept separate because the player
// copy is private to ImmersivePlayer.kt.
// ---------------------------------------------------------------------------

private val ambientColorCache = ConcurrentHashMap<String, Color>()

private fun extractArtworkPrimary(url: String): Color? {
    val bitmap = loadCoverBitmapForAmbient(url) ?: return null
    val tiny = try {
        Bitmap.createScaledBitmap(bitmap, 10, 10, true)
    } catch (error: Exception) {
        return null
    }
    var sinSum = 0.0
    var cosSum = 0.0
    var satSum = 0.0
    var brightSum = 0.0
    var weightSum = 0.0
    val hsv = FloatArray(3)
    for (y in 0 until 10) {
        for (x in 0 until 10) {
            val pixel = tiny.getPixel(x, y)
            if (android.graphics.Color.alpha(pixel) <= 25) continue
            android.graphics.Color.colorToHSV(pixel, hsv)
            val hue = hsv[0] / 360.0
            val saturation = hsv[1].toDouble()
            val brightness = hsv[2].toDouble()
            val weight = maxOf(saturation * (1.0 - abs(brightness - 0.55)), 0.01)
            val angle = hue * 2.0 * Math.PI
            sinSum += sin(angle) * weight
            cosSum += cos(angle) * weight
            satSum += saturation * weight
            brightSum += brightness * weight
            weightSum += weight
        }
    }
    if (weightSum <= 0.0) return null
    var hue = atan2(sinSum, cosSum) / (2.0 * Math.PI)
    if (hue < 0) hue += 1.0
    val saturation = minOf(satSum / weightSum * 1.15, 0.72)
    val brightness = brightSum / weightSum
    return Color(
        android.graphics.Color.HSVToColor(
            floatArrayOf(
                (hue * 360.0).toFloat(),
                saturation.toFloat(),
                brightness.coerceIn(0.32, 0.5).toFloat(),
            ),
        ),
    )
}

private fun loadCoverBitmapForAmbient(url: String): Bitmap? {
    if (!url.startsWith("http://") && !url.startsWith("https://")) {
        val path = url.removePrefix("file://")
        return runCatching {
            val options = BitmapFactory.Options().apply { inSampleSize = 8 }
            BitmapFactory.decodeFile(path, options)
        }.getOrNull()
    }
    var connection: HttpURLConnection? = null
    return try {
        connection = (URL(normalizeCoverUrl(url)).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 15_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "Pinely Android")
        }
        if (connection.responseCode !in 200..299) return null
        val bytes = connection.inputStream.use { it.readBytes() }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sampleSize = 1
        while (bounds.outWidth / (sampleSize * 2) >= 64 &&
            bounds.outHeight / (sampleSize * 2) >= 64
        ) {
            sampleSize *= 2
        }
        val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    } catch (error: Exception) {
        null
    } finally {
        connection?.disconnect()
    }
}
