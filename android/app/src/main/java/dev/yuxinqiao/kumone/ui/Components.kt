package dev.yuxinqiao.kumone.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.yuxinqiao.kumone.data.MembershipBadgeInfo
import dev.yuxinqiao.kumone.data.RunLog
import dev.yuxinqiao.kumone.data.MembershipKind
import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * Shared Pinely UI components, drawn to match the iOS screenshots.
 * No icon library is declared, so glyphs are hand-drawn vectors on a 24x24
 * grid (see [PinelyIcon]). Cover images load over HttpURLConnection with an
 * in-memory cache; loading/failure shows a gradient placeholder.
 */

// ---------------------------------------------------------------------------
// Vector icons (24x24 grid, scaled to the requested size)
// ---------------------------------------------------------------------------

enum class PinelyGlyph {
    Home, Grid, Roam, Person, Search, Gear, MusicNote, Droplet, HeartCircle,
    Heart, Weave, Calendar, Clock, Star, Layers, DownloadCircle,
    ChevronRight, ChevronDown, ChevronLeft, Swap, Play, Pause, Prev, Next,
    Shuffle, Repeat, Queue, Check, Plus, Close, More, ArrowUp, ArrowDown,
    Wave, RoamOutline, Lyrics, Trash,
}

/**
 * Draws one glyph. [cutout] is the colour used for knock-out details inside
 * filled shapes (e.g. the waves inside the roam circle); pass the colour of
 * whatever sits behind the icon so it reads as a cut-out in both modes.
 */
@Composable
fun PinelyIcon(
    glyph: PinelyGlyph,
    color: Color,
    modifier: Modifier = Modifier,
    size: Dp = 24.dp,
    cutout: Color = Color.White,
) {
    Canvas(modifier = modifier.size(size)) {
        val s = this.size.minDimension / 24f
        fun p(x: Float, y: Float) = Offset(x * s, y * s)
        fun path(block: Path.() -> Unit): Path = Path().apply(block)
        fun fillPath(points: List<Pair<Float, Float>>): Path = path {
            points.forEachIndexed { index, (x, y) ->
                if (index == 0) moveTo(x * s, y * s) else lineTo(x * s, y * s)
            }
            close()
        }
        fun strokeLine(a: Offset, b: Offset, width: Float, tint: Color = color) {
            drawLine(tint, a, b, strokeWidth = width * s, cap = StrokeCap.Round)
        }
        fun heartPath(cx: Float, cy: Float, w: Float): Path = path {
            val h = w * 0.92f
            moveTo(cx * s, (cy + h * 0.38f) * s)
            cubicTo(
                (cx - w * 0.62f) * s, (cy - h * 0.08f) * s,
                (cx - w * 0.30f) * s, (cy - h * 0.52f) * s,
                cx * s, (cy - h * 0.18f) * s,
            )
            cubicTo(
                (cx + w * 0.30f) * s, (cy - h * 0.52f) * s,
                (cx + w * 0.62f) * s, (cy - h * 0.08f) * s,
                cx * s, (cy + h * 0.38f) * s,
            )
            close()
        }
        fun waveArcs(cx: Float, cy: Float, tint: Color, width: Float) {
            // Three ")" arcs opening right, like the iOS roam glyph.
            listOf(2.6f, 5.0f, 7.4f).forEach { r ->
                drawArc(
                    color = tint,
                    startAngle = -52f,
                    sweepAngle = 104f,
                    useCenter = false,
                    topLeft = p(cx - r, cy - r),
                    size = Size(2 * r * s, 2 * r * s),
                    style = Stroke(width = width * s, cap = StrokeCap.Round),
                )
            }
        }

        when (glyph) {
            PinelyGlyph.Home -> {
                drawPath(
                    fillPath(
                        listOf(
                            12f to 2.6f, 21.6f to 11f, 19.4f to 11f, 19.4f to 21f,
                            4.6f to 21f, 4.6f to 11f, 2.4f to 11f,
                        ),
                    ),
                    color,
                )
                // Door cut-out.
                drawRoundRect(
                    color = cutout,
                    topLeft = p(9.9f, 14.6f),
                    size = Size(4.2f * s, 6.4f * s),
                    cornerRadius = CornerRadius(1f * s, 1f * s),
                )
            }
            PinelyGlyph.Grid -> {
                listOf(3.4f to 3.4f, 13.2f to 3.4f, 3.4f to 13.2f, 13.2f to 13.2f)
                    .forEach { (x, y) ->
                        drawRoundRect(
                            color = color,
                            topLeft = p(x, y),
                            size = Size(7.4f * s, 7.4f * s),
                            cornerRadius = CornerRadius(2f * s, 2f * s),
                        )
                    }
            }
            PinelyGlyph.Roam -> {
                drawCircle(color, radius = 10.2f * s, center = p(12f, 12f))
                waveArcs(9.4f, 12f, cutout, 1.9f)
            }
            PinelyGlyph.RoamOutline -> {
                drawCircle(
                    color, radius = 10f * s, center = p(12f, 12f),
                    style = Stroke(width = 1.7f * s),
                )
                waveArcs(9.6f, 12f, color, 1.7f)
            }
            PinelyGlyph.Wave -> waveArcs(7.5f, 12f, color, 2.1f)
            PinelyGlyph.Person -> {
                drawCircle(color, radius = 10.2f * s, center = p(12f, 12f))
                drawCircle(cutout, radius = 3.6f * s, center = p(12f, 9.6f))
                drawArc(
                    color = cutout,
                    startAngle = 180f,
                    sweepAngle = 180f,
                    useCenter = true,
                    topLeft = p(5.4f, 13.2f),
                    size = Size(13.2f * s, 10.5f * s),
                )
            }
            PinelyGlyph.Search -> {
                drawCircle(
                    color, radius = 7.2f * s, center = p(10.6f, 10.6f),
                    style = Stroke(width = 2.4f * s),
                )
                strokeLine(p(16f, 16f), p(21.2f, 21.2f), 2.6f)
            }
            PinelyGlyph.Gear -> {
                for (i in 0 until 8) {
                    val angle = i * PI / 4.0
                    val inner = 6.4f
                    val outer = 9.6f
                    strokeLine(
                        p(12f + inner * cos(angle).toFloat(), 12f + inner * sin(angle).toFloat()),
                        p(12f + outer * cos(angle).toFloat(), 12f + outer * sin(angle).toFloat()),
                        2.7f,
                    )
                }
                drawCircle(
                    color, radius = 6.2f * s, center = p(12f, 12f),
                    style = Stroke(width = 2.2f * s),
                )
                drawCircle(
                    color, radius = 2.6f * s, center = p(12f, 12f),
                    style = Stroke(width = 2f * s),
                )
            }
            PinelyGlyph.MusicNote -> {
                // Stem + flag + tilted note head.
                drawPath(
                    fillPath(
                        listOf(
                            14.6f to 3.2f, 20.4f to 5.2f, 20.4f to 8.6f,
                            16.9f to 6.9f, 16.9f to 16.8f, 14.6f to 16.8f,
                        ),
                    ),
                    color,
                )
                rotate(degrees = -18f, pivot = p(11.2f, 18.2f)) {
                    drawOval(
                        color = color,
                        topLeft = p(6.8f, 15.2f),
                        size = Size(8.8f * s, 6.2f * s),
                    )
                }
            }
            PinelyGlyph.Droplet -> {
                drawPath(
                    path {
                        moveTo(12f * s, 2.4f * s)
                        cubicTo(12f * s, 2.4f * s, 19.6f * s, 11.2f * s, 19.6f * s, 15.4f * s)
                        cubicTo(19.6f * s, 19.6f * s, 16.2f * s, 22f * s, 12f * s, 22f * s)
                        cubicTo(7.8f * s, 22f * s, 4.4f * s, 19.6f * s, 4.4f * s, 15.4f * s)
                        cubicTo(4.4f * s, 11.2f * s, 12f * s, 2.4f * s, 12f * s, 2.4f * s)
                        close()
                    },
                    color,
                )
            }
            PinelyGlyph.HeartCircle -> {
                drawCircle(color, radius = 10.2f * s, center = p(12f, 12f))
                drawPath(heartPath(12f, 12.4f, 11f), cutout)
            }
            PinelyGlyph.Heart -> drawPath(heartPath(12f, 12.6f, 19f), color)
            PinelyGlyph.Weave -> {
                // 编织结： six interlaced rings around the centre.
                for (i in 0 until 6) {
                    val angle = i * PI / 3.0 - PI / 2.0
                    val cx = 12f + 4.6f * cos(angle).toFloat()
                    val cy = 12f + 4.6f * sin(angle).toFloat()
                    drawCircle(
                        color, radius = 4.4f * s, center = p(cx, cy),
                        style = Stroke(width = 1.9f * s),
                    )
                }
            }
            PinelyGlyph.Calendar -> {
                drawRoundRect(
                    color = color,
                    topLeft = p(3f, 4.6f),
                    size = Size(18f * s, 16.4f * s),
                    cornerRadius = CornerRadius(3.4f * s, 3.4f * s),
                )
                drawRect(cutout, topLeft = p(3f, 8.6f), size = Size(18f * s, 1.6f * s))
                listOf(7f, 12f, 17f).forEach { x ->
                    listOf(13.4f, 17.4f).forEach { y ->
                        drawCircle(cutout, radius = 1.15f * s, center = p(x, y))
                    }
                }
            }
            PinelyGlyph.Clock -> {
                drawCircle(color, radius = 10.2f * s, center = p(12f, 12f))
                strokeLine(p(12f, 12f), p(12f, 6.4f), 2.1f, cutout)
                strokeLine(p(12f, 12f), p(16.2f, 14.2f), 2.1f, cutout)
            }
            PinelyGlyph.Star -> {
                val points = (0 until 10).map { i ->
                    val angle = -PI / 2.0 + i * PI / 5.0
                    val r = if (i % 2 == 0) 10.4f else 4.4f
                    (12f + r * cos(angle).toFloat()) to (12f + r * sin(angle).toFloat())
                }
                drawPath(fillPath(points), color)
            }
            PinelyGlyph.Layers -> {
                drawPath(
                    fillPath(listOf(12f to 2.8f, 21.4f to 8f, 12f to 13.2f, 2.6f to 8f)),
                    color,
                )
                listOf(13.6f, 17.8f).forEach { y ->
                    drawPath(
                        path {
                            moveTo(3.4f * s, y * s)
                            lineTo(12f * s, (y + 4.4f) * s)
                            lineTo(20.6f * s, y * s)
                        },
                        color,
                        style = Stroke(width = 2.2f * s, cap = StrokeCap.Round),
                    )
                }
            }
            PinelyGlyph.DownloadCircle -> {
                drawCircle(color, radius = 10.2f * s, center = p(12f, 12f))
                strokeLine(p(12f, 6.4f), p(12f, 15.4f), 2.3f, cutout)
                strokeLine(p(7.8f, 11.6f), p(12f, 15.8f), 2.3f, cutout)
                strokeLine(p(16.2f, 11.6f), p(12f, 15.8f), 2.3f, cutout)
            }
            PinelyGlyph.ChevronRight -> {
                strokeLine(p(9f, 4.6f), p(16.4f, 12f), 2.5f)
                strokeLine(p(16.4f, 12f), p(9f, 19.4f), 2.5f)
            }
            PinelyGlyph.ChevronLeft -> {
                strokeLine(p(15f, 4.6f), p(7.6f, 12f), 2.5f)
                strokeLine(p(7.6f, 12f), p(15f, 19.4f), 2.5f)
            }
            PinelyGlyph.ChevronDown -> {
                strokeLine(p(4.6f, 9f), p(12f, 16.4f), 2.5f)
                strokeLine(p(12f, 16.4f), p(19.4f, 9f), 2.5f)
            }
            PinelyGlyph.Swap -> {
                strokeLine(p(4f, 8.2f), p(18.6f, 8.2f), 2.2f)
                strokeLine(p(14.8f, 4.6f), p(18.8f, 8.2f), 2.2f)
                strokeLine(p(14.8f, 11.8f), p(18.8f, 8.2f), 2.2f)
                strokeLine(p(20f, 15.8f), p(5.4f, 15.8f), 2.2f)
                strokeLine(p(9.2f, 12.2f), p(5.2f, 15.8f), 2.2f)
                strokeLine(p(9.2f, 19.4f), p(5.2f, 15.8f), 2.2f)
            }
            PinelyGlyph.Play -> drawPath(
                fillPath(listOf(7.4f to 4.6f, 19.6f to 12f, 7.4f to 19.4f)),
                color,
            )
            PinelyGlyph.Pause -> {
                drawRoundRect(
                    color, topLeft = p(6.4f, 5f), size = Size(4f * s, 14f * s),
                    cornerRadius = CornerRadius(1.2f * s, 1.2f * s),
                )
                drawRoundRect(
                    color, topLeft = p(13.6f, 5f), size = Size(4f * s, 14f * s),
                    cornerRadius = CornerRadius(1.2f * s, 1.2f * s),
                )
            }
            PinelyGlyph.Prev -> {
                drawPath(fillPath(listOf(12.6f to 5.6f, 4.6f to 12f, 12.6f to 18.4f)), color)
                drawPath(fillPath(listOf(20.4f to 5.6f, 12.4f to 12f, 20.4f to 18.4f)), color)
            }
            PinelyGlyph.Next -> {
                drawPath(fillPath(listOf(3.6f to 5.6f, 11.6f to 12f, 3.6f to 18.4f)), color)
                drawPath(fillPath(listOf(11.4f to 5.6f, 19.4f to 12f, 11.4f to 18.4f)), color)
            }
            PinelyGlyph.Shuffle -> {
                strokeLine(p(3.6f, 6.4f), p(8.4f, 6.4f), 2.1f)
                strokeLine(p(15.6f, 17.6f), p(20.4f, 17.6f), 2.1f)
                drawPath(
                    path {
                        moveTo(8.4f * s, 6.4f * s)
                        cubicTo(13f * s, 6.4f * s, 11f * s, 17.6f * s, 15.6f * s, 17.6f * s)
                    },
                    color,
                    style = Stroke(width = 2.1f * s, cap = StrokeCap.Round),
                )
                strokeLine(p(3.6f, 17.6f), p(8.4f, 17.6f), 2.1f)
                strokeLine(p(15.6f, 6.4f), p(20.4f, 6.4f), 2.1f)
                drawPath(
                    path {
                        moveTo(8.4f * s, 17.6f * s)
                        cubicTo(13f * s, 17.6f * s, 11f * s, 6.4f * s, 15.6f * s, 6.4f * s)
                    },
                    color,
                    style = Stroke(width = 2.1f * s, cap = StrokeCap.Round),
                )
                strokeLine(p(17.4f, 3.8f), p(20.6f, 6.4f), 2.1f)
                strokeLine(p(17.4f, 9f), p(20.6f, 6.4f), 2.1f)
                strokeLine(p(17.4f, 15f), p(20.6f, 17.6f), 2.1f)
                strokeLine(p(17.4f, 20.2f), p(20.6f, 17.6f), 2.1f)
            }
            PinelyGlyph.Repeat -> {
                drawArc(
                    color = color,
                    startAngle = -38f,
                    sweepAngle = 256f,
                    useCenter = false,
                    topLeft = p(4.4f, 4.4f),
                    size = Size(15.2f * s, 15.2f * s),
                    style = Stroke(width = 2.2f * s, cap = StrokeCap.Round),
                )
                strokeLine(p(18.2f, 2.8f), p(19.9f, 7f), 2.2f)
                strokeLine(p(15.4f, 5.2f), p(19.9f, 7f), 2.2f)
            }
            PinelyGlyph.Queue -> {
                listOf(6.4f, 12f, 17.6f).forEach { y ->
                    strokeLine(p(9.6f, y), p(20.6f, y), 2.2f)
                }
                drawPath(fillPath(listOf(3.4f to 8.8f, 7.4f to 12f, 3.4f to 15.2f)), color)
            }
            PinelyGlyph.Lyrics -> {
                listOf(5.6f, 10.4f, 15.2f, 20f).forEachIndexed { index, y ->
                    val end = if (index % 2 == 0) 20.4f else 15.6f
                    strokeLine(p(3.6f, y), p(end, y), 2.2f)
                }
            }
            PinelyGlyph.Check -> {
                strokeLine(p(4.4f, 12.6f), p(9.8f, 18f), 2.6f)
                strokeLine(p(9.8f, 18f), p(19.6f, 6.2f), 2.6f)
            }
            PinelyGlyph.Plus -> {
                strokeLine(p(12f, 5f), p(12f, 19f), 2.4f)
                strokeLine(p(5f, 12f), p(19f, 12f), 2.4f)
            }
            PinelyGlyph.Close -> {
                strokeLine(p(6f, 6f), p(18f, 18f), 2.4f)
                strokeLine(p(18f, 6f), p(6f, 18f), 2.4f)
            }
            PinelyGlyph.More -> {
                listOf(5.4f, 12f, 18.6f).forEach { x ->
                    drawCircle(color, radius = 1.9f * s, center = p(x, 12f))
                }
            }
            PinelyGlyph.ArrowUp -> {
                strokeLine(p(12f, 19.4f), p(12f, 5.4f), 2.4f)
                strokeLine(p(6f, 11f), p(12f, 5f), 2.4f)
                strokeLine(p(18f, 11f), p(12f, 5f), 2.4f)
            }
            PinelyGlyph.ArrowDown -> {
                strokeLine(p(12f, 4.6f), p(12f, 18.6f), 2.4f)
                strokeLine(p(6f, 13f), p(12f, 19f), 2.4f)
                strokeLine(p(18f, 13f), p(12f, 19f), 2.4f)
            }
            PinelyGlyph.Trash -> {
                strokeLine(p(4f, 6.4f), p(20f, 6.4f), 2.2f)
                strokeLine(p(9.4f, 6.4f), p(9.8f, 3.8f), 2.2f)
                strokeLine(p(14.6f, 6.4f), p(14.2f, 3.8f), 2.2f)
                strokeLine(p(9.8f, 3.8f), p(14.2f, 3.8f), 2.2f)
                drawPath(
                    path {
                        moveTo(6f * s, 6.4f * s)
                        lineTo(7.2f * s, 20.2f * s)
                        lineTo(16.8f * s, 20.2f * s)
                        lineTo(18f * s, 6.4f * s)
                    },
                    color,
                    style = Stroke(width = 2.2f * s, cap = StrokeCap.Round),
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Covers
// ---------------------------------------------------------------------------

private val coverCache = ConcurrentHashMap<String, ImageBitmap>()

/** One lock per cover URL so a shelf of cards (plus cover-flow
 *  reflections of the same artwork) shares a single download instead
 *  of stampeding the CDN with identical requests. */
private val coverLoadLocks = ConcurrentHashMap<String, Any>()

/**
 * Platform cover URLs are often plain http (NetEase picUrl, QQ pic) or
 * protocol-relative; the network security config blocks cleartext, so
 * covers silently failed. All three CDNs serve https on the same host.
 * NetEase covers also get the CDN resize parameter iOS uses
 * (`resizedImageURL`): without it a shelf downloads full-size artwork
 * for every card and the gradient placeholder lingers for seconds.
 */
internal fun normalizeCoverUrl(url: String): String {
    val trimmed = url.trim()
    val https = when {
        trimmed.startsWith("//") -> "https:$trimmed"
        trimmed.startsWith("http://", ignoreCase = true) ->
            "https://" + trimmed.substring(7)
        else -> trimmed
    }
    return neteaseResizedCoverUrl(https)
}

private fun neteaseResizedCoverUrl(url: String): String {
    val host = url.substringAfter("://", "").substringBefore("/").substringBefore(":")
    if (!host.endsWith(".music.126.net")) return url
    val base = url.substringBefore("?")
    val query = url.substringAfter("?", "")
        .split("&")
        .filter { it.isNotEmpty() && !it.startsWith("param=") }
    return (listOf(base) + listOf((query + "param=640y640").joinToString("&")))
        .joinToString("?")
}

private val placeholderGradients: List<Pair<Color, Color>> = listOf(
    Color(0xFF3A3A3C) to Color(0xFF1C1C1E),
    Color(0xFF5E5CE6) to Color(0xFF2C2C54),
    Color(0xFFBF5AF2) to Color(0xFF4A1D6B),
    Color(0xFFFF6482) to Color(0xFF6E1428),
    Color(0xFFFF9F0A) to Color(0xFF6B3A00),
    Color(0xFF30D158) to Color(0xFF0B4D24),
    Color(0xFF64D2FF) to Color(0xFF0B3D5C),
    Color(0xFFAC8E68) to Color(0xFF4A3A22),
)

@Composable
fun RemoteCover(
    url: String?,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 9.dp,
    shadowElevation: Dp = 3.dp,
) {
    val shape = RoundedCornerShape(cornerRadius)
    // Cache key is the normalized URL everywhere. Looking the cache up
    // by the raw (often http) URL while storing under the normalized
    // https one missed on every fresh composition, so scrolling a
    // shelf repainted the gradient and re-downloaded every cover.
    val target = remember(url) {
        url?.takeIf { it.isNotBlank() }?.let(::normalizeCoverUrl)
    }
    var bitmap by remember(target) { mutableStateOf(target?.let { coverCache[it] }) }

    LaunchedEffect(target) {
        val key = target ?: return@LaunchedEffect
        if (bitmap != null) return@LaunchedEffect
        // One retry: a single transient CDN failure used to leave the
        // gradient placeholder up for the life of the composition.
        repeat(2) { attempt ->
            val loaded = withContext(Dispatchers.IO) { loadCoverCached(key) }
            if (loaded != null) {
                bitmap = loaded
                return@LaunchedEffect
            }
            if (attempt == 0) delay(600)
        }
    }

    val gradient = remember(url) {
        val index = ((url?.hashCode() ?: 0) and Int.MAX_VALUE) % placeholderGradients.size
        val pair = placeholderGradients[index]
        Brush.linearGradient(listOf(pair.first, pair.second))
    }

    Box(
        modifier = modifier
            .shadow(elevation = shadowElevation, shape = shape, clip = false)
            .clip(shape)
            .background(gradient),
        contentAlignment = Alignment.Center,
    ) {
        val image = bitmap
        if (image != null) {
            Image(
                bitmap = image,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            PinelyIcon(
                glyph = PinelyGlyph.MusicNote,
                color = Color.White.copy(alpha = 0.85f),
                size = 22.dp,
            )
        }
    }
}

/** Cache-coalesced load: concurrent callers for one URL wait for the
 *  first download and then read the shared cache. */
private fun loadCoverCached(url: String): ImageBitmap? {
    coverCache[url]?.let { return it }
    val lock = coverLoadLocks.computeIfAbsent(url) { Any() }
    synchronized(lock) {
        coverCache[url]?.let { return it }
        val loaded = loadCoverBitmap(url)
        if (loaded != null) coverCache[url] = loaded
        return loaded
    }
}

private fun loadCoverBitmap(url: String): ImageBitmap? {
    // Custom account avatars live in app-private files; decode them locally.
    if (!url.startsWith("http://") && !url.startsWith("https://")) {
        val path = url.removePrefix("file://")
        val decoded = runCatching {
            BitmapFactory.decodeFile(path)?.asImageBitmap()
        }.getOrNull()
        if (decoded == null) {
            // Throttled: a shelf recomposing can retry this in a loop.
            RunLog.logThrottled(
                RunLog.Level.WARN, "cover", "cover-file", "本地封面/头像文件解码失败",
            )
        }
        return decoded
    }
    // Host only in the log — never the full cover URL.
    val host = runCatching { URL(url).host }.getOrNull() ?: "未知域名"
    var connection: HttpURLConnection? = null
    return try {
        connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 15_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "Pinely Android")
        }
        val status = connection.responseCode
        if (status !in 200..299) {
            RunLog.logThrottled(
                RunLog.Level.WARN, "cover", "cover-http",
                "封面加载失败（$host）：HTTP $status",
            )
            return null
        }
        val bytes = connection.inputStream.use { it.readBytes() }
        // Downsample big covers so list scrolling stays cheap.
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sampleSize = 1
        while (bounds.outWidth / (sampleSize * 2) >= 512 &&
            bounds.outHeight / (sampleSize * 2) >= 512
        ) {
            sampleSize *= 2
        }
        val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded =
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
        if (decoded == null) {
            RunLog.logThrottled(
                RunLog.Level.WARN, "cover", "cover-decode",
                "封面解码失败（$host，${bytes.size} 字节）",
            )
        }
        decoded
    } catch (error: Exception) {
        RunLog.logThrottled(
            RunLog.Level.WARN, "cover", "cover-error",
            "封面加载失败（$host）", error,
        )
        null
    } finally {
        connection?.disconnect()
    }
}

/** Round avatar with a person-glyph fallback (never a fake photo). */
@Composable
fun AvatarImage(url: String?, size: Dp, modifier: Modifier = Modifier) {
    if (url.isNullOrBlank()) {
        Box(
            modifier = modifier
                .size(size)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center,
        ) {
            PinelyIcon(
                glyph = PinelyGlyph.Person,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                size = size * 0.72f,
                cutout = MaterialTheme.colorScheme.surfaceVariant,
            )
        }
    } else {
        RemoteCover(
            url = url,
            modifier = modifier.size(size),
            cornerRadius = size / 2,
            shadowElevation = 0.dp,
        )
    }
}

// ---------------------------------------------------------------------------
// Rows / cards
// ---------------------------------------------------------------------------

@Composable
fun TrackRow(
    track: Track,
    isCurrent: Boolean = false,
    isFavorite: Boolean = false,
    loading: Boolean = false,
    showDivider: Boolean = true,
    onClick: () -> Unit,
    onFavorite: (() -> Unit)? = null,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RemoteCover(
                url = track.coverUrl,
                modifier = Modifier.size(44.dp),
                cornerRadius = 8.dp,
                shadowElevation = 3.dp,
            )
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (isCurrent) {
                        PinelyIcon(
                            glyph = PinelyGlyph.Wave,
                            color = MaterialTheme.colorScheme.onSurface,
                            size = 13.dp,
                        )
                        Spacer(Modifier.width(4.dp))
                    }
                    Text(
                        text = track.title.ifBlank { "未知歌曲" },
                        style = MaterialTheme.typography.titleSmall,
                        fontSize = 13.sp,
                        lineHeight = 16.sp,
                        fontWeight = if (isCurrent) FontWeight.Bold else FontWeight.SemiBold,
                        color = if (track.grey) {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        } else {
                            MaterialTheme.colorScheme.onSurface
                        },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.height(2.dp))
                Text(
                    text = listOf(track.artists, track.album)
                        .filter { it.isNotBlank() }
                        .joinToString(" · ")
                        .ifBlank { track.platform.displayName },
                    style = MaterialTheme.typography.bodySmall,
                    fontSize = 11.5.sp,
                    lineHeight = 14.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                track.subtitle?.takeIf { it.isNotBlank() }?.let { subtitle ->
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Spacer(Modifier.width(8.dp))
            if (track.durationMs > 0) {
                Text(
                    text = formatDuration(track.durationMs),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.width(4.dp))
            }
            if (loading) {
                CircularProgressIndicator(
                    modifier = Modifier.size(18.dp),
                    strokeWidth = 2.dp,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            } else if (onFavorite != null) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable(onClick = onFavorite)
                        .padding(6.dp),
                ) {
                    PinelyIcon(
                        glyph = PinelyGlyph.Heart,
                        color = if (isFavorite) {
                            PinelyColors.FavoriteRed
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f)
                        },
                        size = 18.dp,
                    )
                }
            }
        }
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 70.dp, end = 16.dp),
                thickness = 0.5.dp,
                color = MaterialTheme.colorScheme.outlineVariant,
            )
        }
    }
}

/**
 * Membership badge next to the nickname (iOS `MembershipBadgeView`):
 * NetEase black-and-gold vinyl pill, QQ green diamond / gold SVIP,
 * Soda pink pill. 10sp bold label, e.g. "黑胶SVIP Lv7".
 */
@Composable
fun MembershipBadge(info: MembershipBadgeInfo, modifier: Modifier = Modifier) {
    val (symbol, foreground, gradient) = when (info.kind) {
        MembershipKind.NETEASE_VINYL -> Triple(
            "◉", Color(0xFFFADE8C),
            listOf(Color(0xFF29241F), Color(0xFF0D0A0A)),
        )
        MembershipKind.NETEASE_SVIP -> Triple(
            "◉", Color(0xFFFADE8C),
            listOf(Color(0xFF59421F), Color(0xFF1F170D)),
        )
        MembershipKind.QQ_GREEN_DIAMOND -> Triple(
            "◆", Color.White,
            listOf(Color(0xFF1AD973), Color(0xFF009E4D)),
        )
        MembershipKind.QQ_LUXURY_GREEN_DIAMOND -> Triple(
            "◆", Color.White,
            listOf(Color(0xFF0DBF8C), Color(0xFF008061)),
        )
        MembershipKind.QQ_SVIP -> Triple(
            "◆", Color.White,
            listOf(Color(0xFFD9A640), Color(0xFF9E6B1F)),
        )
        MembershipKind.SODA_VIP -> Triple(
            "●", Color.White,
            listOf(Color(0xFFFF598C), Color(0xFFE63366)),
        )
        MembershipKind.GENERIC_VIP -> Triple(
            "◆", Color.White,
            listOf(Color(0xFF8E8E93), Color(0xFF636366)),
        )
    }
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(Brush.linearGradient(gradient))
            .border(
                width = 0.7.dp,
                color = foreground.copy(alpha = 0.45f),
                shape = RoundedCornerShape(50),
            )
            .padding(horizontal = 5.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = symbol,
            fontSize = 7.5.sp,
            lineHeight = 9.5.sp,
            fontWeight = FontWeight.Bold,
            color = foreground,
            maxLines = 1,
        )
        Spacer(Modifier.width(3.dp))
        Text(
            text = t(info.label),
            fontSize = 9.5.sp,
            lineHeight = 11.5.sp,
            fontWeight = FontWeight.Bold,
            color = foreground,
            maxLines = 1,
        )
    }
}

/** Play-count badge pinned to a cover's top-right, as in the iOS screenshots. */
@Composable
fun PlayCountBadge(playCount: Long, modifier: Modifier = Modifier) {
    if (playCount <= 0) return
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(Color.Black.copy(alpha = 0.42f))
            .padding(horizontal = 6.dp, vertical = 2.5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PinelyIcon(glyph = PinelyGlyph.Play, color = Color.White, size = 8.5.dp)
        Spacer(Modifier.width(3.dp))
        Text(
            text = formatPlayCount(playCount),
            style = MaterialTheme.typography.labelSmall,
            fontSize = 10.sp,
            lineHeight = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            maxLines = 1,
        )
    }
}

@Composable
fun PlaylistCard(
    playlist: Playlist,
    modifier: Modifier = Modifier,
    showTrackCount: Boolean = false,
    onClick: () -> Unit,
) {
    Column(modifier = modifier.clickable(onClick = onClick)) {
        Box {
            RemoteCover(
                url = playlist.coverUrl,
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(1f),
                cornerRadius = 10.dp,
                shadowElevation = 4.dp,
            )
            PlayCountBadge(
                playCount = playlist.playCount,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(6.dp),
            )
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = playlist.name.ifBlank { "未命名歌单" },
            style = MaterialTheme.typography.bodyMedium,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            lineHeight = 16.sp,
        )
        if (showTrackCount && playlist.trackCount > 0) {
            Spacer(Modifier.height(2.dp))
            Text(
                text = "${playlist.trackCount} 首",
                style = MaterialTheme.typography.bodySmall,
                fontSize = 11.sp,
                lineHeight = 13.5.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
    }
}

/** 多平台货架灰卡： black glyph + title + grey subtitle (iOS shelf card). */
@Composable
fun ShelfCard(
    glyph: PinelyGlyph,
    title: String,
    subtitle: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 12.dp),
    ) {
        PinelyIcon(
            glyph = glyph,
            color = MaterialTheme.colorScheme.onSurface,
            size = 23.dp,
            cutout = MaterialTheme.colorScheme.surfaceVariant,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.titleMedium,
            fontSize = 14.sp,
            lineHeight = 17.sp,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(3.dp))
        Text(
            text = subtitle,
            style = MaterialTheme.typography.bodyMedium,
            fontSize = 12.sp,
            lineHeight = 15.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Category capsule: selected = black pill/white text, rest = grey pill. */
@Composable
fun CategoryChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val container = if (selected) {
        MaterialTheme.colorScheme.onSurface
    } else {
        MaterialTheme.colorScheme.surfaceVariant
    }
    val content = if (selected) {
        MaterialTheme.colorScheme.surface
    } else {
        MaterialTheme.colorScheme.onSurface
    }
    Text(
        text = label,
        style = MaterialTheme.typography.bodyMedium,
        fontSize = 13.sp,
        lineHeight = 16.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = content,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(container)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        maxLines = 1,
    )
}

@Composable
fun SectionHeader(
    title: String,
    actionText: String? = null,
    onAction: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = title,
            fontSize = 18.sp,
            lineHeight = 22.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
        )
        if (actionText != null && onAction != null) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onAction)
                    .padding(horizontal = 4.dp, vertical = 4.dp),
            ) {
                Text(
                    text = actionText,
                    style = MaterialTheme.typography.labelLarge,
                    fontSize = 12.sp,
                    lineHeight = 15.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                PinelyIcon(
                    glyph = PinelyGlyph.ChevronRight,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    size = 13.dp,
                )
            }
        }
    }
}

@Composable
fun SourceBadge(platform: MusicPlatform, modifier: Modifier = Modifier) {
    Text(
        text = platform.badge,
        style = MaterialTheme.typography.labelSmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier
            .clip(RoundedCornerShape(5.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .padding(horizontal = 7.dp, vertical = 3.dp),
    )
}

@Composable
fun EmptyHint(text: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp, vertical = 22.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        PinelyIcon(
            glyph = PinelyGlyph.MusicNote,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.55f),
            size = 34.dp,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            fontSize = 13.sp,
            lineHeight = 17.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

/**
 * Human-readable load failure. Callers pass a plain-language sentence only;
 * raw decoder/network errors go to the log, never to the screen.
 */
@Composable
fun LoadErrorHint(text: String, onRetry: (() -> Unit)? = null) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            fontSize = 13.sp,
            lineHeight = 17.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        if (onRetry != null) {
            Spacer(Modifier.height(12.dp))
            Text(
                text = "重新加载",
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .clickable(onClick = onRetry)
                    .padding(horizontal = 14.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
fun CenterLoading(modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(vertical = 22.dp),
        contentAlignment = Alignment.Center,
    ) {
        CircularProgressIndicator(color = MaterialTheme.colorScheme.onSurface)
    }
}

/** Frosted-glass pill surface used by the mini player and the tab bar. */
@Composable
fun GlassPill(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 50.dp,
    content: @Composable () -> Unit,
) {
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .shadow(elevation = 14.dp, shape = shape, clip = false)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.82f))
            .border(
                width = 0.7.dp,
                color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f),
                shape = shape,
            ),
    ) {
        content()
    }
}

// ---------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------

fun formatDuration(ms: Long): String {
    if (ms <= 0L) return "0:00"
    val totalSeconds = ms / 1000L
    val hours = totalSeconds / 3600L
    val minutes = (totalSeconds % 3600L) / 60L
    val seconds = totalSeconds % 60L
    val secondsText = seconds.toString().padStart(2, '0')
    return if (hours > 0) {
        "$hours:${minutes.toString().padStart(2, '0')}:$secondsText"
    } else {
        "$minutes:$secondsText"
    }
}

/** iOS style: 257.0亿 / 12.1万 / 5017 (always one decimal above 万）. */
fun formatPlayCount(count: Long): String = when {
    count >= 100_000_000L -> oneDecimal(count / 100_000_000.0) + "亿"
    count >= 10_000L -> oneDecimal(count / 10_000.0) + "万"
    else -> count.toString()
}

private fun oneDecimal(value: Double): String {
    val rounded = Math.round(value * 10.0) / 10.0
    val whole = rounded.toLong()
    val tenth = Math.round((rounded - whole) * 10.0)
    return "$whole.$tenth"
}
