package dev.yuxinqiao.kumone.data.plugins

import org.json.JSONArray
import org.json.JSONObject

/**
 * Plugin system models, ported from iOS
 * `Sources/Kite/Core/Plugins/PluginModels.swift` (0.1.7 / Beta36).
 *
 * A plugin is a single JavaScript file. Native Pinely plugins embed a JSON
 * manifest in a `kite-plugin` block comment; lx-music style custom-source
 * scripts declare `@name` / `@version` / `@author` header lines and import
 * through the same path with the [PluginCapability.AUDIO_SOURCE] capability.
 *
 * Plugins are untrusted input: manifests decode tolerantly, identifiers are
 * sanitised before they ever touch the file system, and scripts only run
 * inside [PluginRuntime]'s sandbox.
 */

enum class PluginCapability(val key: String, val displayName: String) {
    AUDIO_SOURCE("audioSource", "音源"),
    SEARCH("search", "搜索"),
    PLAYLIST("playlist", "歌单"),
    COMMENTS("comments", "评论"),
    LYRICS("lyrics", "歌词"),
    ;

    companion object {
        fun fromKey(key: String): PluginCapability? = entries.firstOrNull { it.key == key }
    }
}

/** Where an installed script came from. */
enum class PluginOrigin(val key: String, val displayName: String) {
    KITE_PLUGIN("kitePlugin", "Pinely 插件"),
    LX_CUSTOM_SOURCE("lxCustomSource", "自定义音源脚本"),
    ;

    companion object {
        fun fromKey(key: String): PluginOrigin =
            entries.firstOrNull { it.key == key } ?: LX_CUSTOM_SOURCE
    }
}

data class PluginManifest(
    val id: String,
    val name: String,
    val version: String = "1.0",
    val author: String = "",
    val description: String? = null,
    val homepage: String? = null,
    val capabilities: List<PluginCapability> = listOf(PluginCapability.AUDIO_SOURCE),
    /** Host API version the script targets. Only 1 exists so far. */
    val apiVersion: Int = 1,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("name", name)
        .put("version", version)
        .put("author", author)
        .put("description", description ?: JSONObject.NULL)
        .put("homepage", homepage ?: JSONObject.NULL)
        .put("capabilities", JSONArray(capabilities.map { it.key }))
        .put("apiVersion", apiVersion)

    companion object {
        /** Tolerant decoding, mirroring the iOS `Decodable` conformance:
         *  missing fields get defaults, unknown capability strings are
         *  dropped, numbers arriving as strings are accepted. */
        fun fromJson(obj: JSONObject): PluginManifest {
            val name = obj.optString("name")
            val id = sanitizedID(obj.optString("id"), fallbackName = name)
            val version = when {
                obj.optString("version").isNotEmpty() -> obj.optString("version")
                obj.has("version") && !obj.isNull("version") ->
                    obj.optDouble("version").toString()
                else -> "1.0"
            }
            val rawCapabilities = obj.optJSONArray("capabilities")
            val capabilities = buildList {
                if (rawCapabilities != null) {
                    for (i in 0 until rawCapabilities.length()) {
                        PluginCapability.fromKey(rawCapabilities.optString(i))
                            ?.takeIf { it !in this }
                            ?.let { add(it) }
                    }
                }
            }.ifEmpty { listOf(PluginCapability.AUDIO_SOURCE) }
            return PluginManifest(
                id = id,
                name = name.ifEmpty { id },
                version = version,
                author = obj.optString("author"),
                description = obj.optStringOrNull("description"),
                homepage = obj.optStringOrNull("homepage"),
                capabilities = capabilities,
                apiVersion = obj.optInt("apiVersion", 1),
            )
        }

        /**
         * File-system-safe identifier: lowercase ASCII letters, digits, `.`,
         * `_`, `-`; anything else collapses to `-`. Falls back to a stable
         * FNV-1a hash of the display name so CJK-only names still get a
         * usable id. Identical scheme to iOS.
         */
        fun sanitizedID(raw: String, fallbackName: String = ""): String {
            val result = StringBuilder()
            for (ch in raw.lowercase()) {
                when {
                    ch in 'a'..'z' || ch in '0'..'9' || ch == '.' || ch == '_' || ch == '-' ->
                        result.append(ch)
                    result.isNotEmpty() && !result.endsWith("-") -> result.append('-')
                }
            }
            var id = result.toString().trim('.', '-', '_')
            if (id.length > 64) id = id.substring(0, 64)
            if (id.isEmpty()) {
                var hash = 0xcbf29ce484222325uL
                for (byte in fallbackName.toByteArray(Charsets.UTF_8)) {
                    hash = hash xor (byte.toInt() and 0xff).toULong()
                    hash *= 0x100000001b3uL
                }
                id = "plugin-" + hash.toString(16)
            }
            return id
        }

        /**
         * Extracts the manifest embedded in a script, if any. Native
         * plugins declare JSON in a block comment:
         * `/* kite-plugin { "id": "…", "capabilities": ["audioSource"] } */`
         * lx-music scripts declare `@name` / `@version` / `@author` /
         * `@description` lines in their header comment.
         */
        fun parse(script: String): Pair<PluginManifest, PluginOrigin>? {
            embeddedManifestJson(script)?.let { json ->
                runCatching { JSONObject(json) }.getOrNull()?.let { obj ->
                    return fromJson(obj) to PluginOrigin.KITE_PLUGIN
                }
            }
            val fields = lxHeaderFields(script)
            val name = fields?.get("name")
            if (!name.isNullOrEmpty()) {
                val manifest = PluginManifest(
                    id = sanitizedID(fields["id"] ?: name, fallbackName = name),
                    name = name,
                    version = fields["version"] ?: "1.0",
                    author = fields["author"] ?: "",
                    description = fields["description"],
                    homepage = fields["homepage"],
                    capabilities = listOf(PluginCapability.AUDIO_SOURCE),
                )
                return manifest to PluginOrigin.LX_CUSTOM_SOURCE
            }
            return null
        }

        /** Whether a script speaks the lx-music host protocol. */
        fun looksLikeLXScript(script: String): Boolean =
            script.contains("lx.on") || script.contains("lx.send") ||
                script.contains("globalThis.lx") || script.contains("EVENT_NAMES")

        private fun embeddedManifestJson(script: String): String? {
            val marker = script.indexOf("kite-plugin")
            if (marker < 0) return null
            val rest = script.substring(marker + "kite-plugin".length)
            val open = rest.indexOf('{')
            if (open < 0) return null
            // Balance braces, ignoring those inside strings.
            var depth = 0
            var inString = false
            var escaped = false
            for (i in open until rest.length) {
                val ch = rest[i]
                when {
                    escaped -> escaped = false
                    ch == '\\' && inString -> escaped = true
                    ch == '"' -> inString = !inString
                    !inString && ch == '{' -> depth++
                    !inString && ch == '}' -> {
                        depth--
                        if (depth == 0) return rest.substring(open, i + 1)
                    }
                }
            }
            return null
        }

        /** `@key value` lines from the leading block comment (lx convention). */
        private fun lxHeaderFields(script: String): Map<String, String>? {
            val head = script.take(4_000)
            if (!head.contains("@name")) return null
            val fields = mutableMapOf<String, String>()
            for (line in head.lineSequence()) {
                val trimmed = line.trim(' ', '\t', '/', '*')
                if (!trimmed.startsWith("@")) continue
                val body = trimmed.drop(1)
                val split = body.indexOf(' ')
                if (split <= 0) continue
                val key = body.substring(0, split).lowercase()
                val value = body.substring(split + 1).trim()
                if (key !in fields && value.isNotEmpty()) fields[key] = value
            }
            return fields.ifEmpty { null }
        }
    }
}

data class InstalledPlugin(
    val manifest: PluginManifest,
    val origin: PluginOrigin,
    /** Script file name inside the plugins directory (`<id>.js`). */
    val fileName: String,
    /** Newly imported plugins start disabled; the user opts in per plugin.
     *  Bundled sources are the exception (default on, iOS Beta28 rule). */
    val isEnabled: Boolean,
    val installedAtMs: Long,
    /** True for the six sources shipped in `assets/plugins/`. Bundled
     *  scripts are refreshed from assets on launch; user imports are not. */
    val isBundled: Boolean = false,
) {
    val id: String get() = manifest.id

    fun toJson(): JSONObject = JSONObject()
        .put("manifest", manifest.toJson())
        .put("origin", origin.key)
        .put("fileName", fileName)
        .put("isEnabled", isEnabled)
        .put("installedAtMs", installedAtMs)
        .put("isBundled", isBundled)

    companion object {
        fun fromJson(obj: JSONObject): InstalledPlugin? {
            val manifestObj = obj.optJSONObject("manifest") ?: return null
            val manifest = PluginManifest.fromJson(manifestObj)
            return InstalledPlugin(
                manifest = manifest,
                origin = PluginOrigin.fromKey(obj.optString("origin")),
                fileName = obj.optString("fileName").ifEmpty { "${manifest.id}.js" },
                isEnabled = obj.optBoolean("isEnabled"),
                installedAtMs = obj.optLong("installedAtMs"),
                isBundled = obj.optBoolean("isBundled"),
            )
        }
    }
}

/** A stream URL a plugin resolved for a track. Always a full track:
 *  preview/trial URLs are rejected before this is constructed. */
data class PluginResolvedSource(
    val pluginID: String,
    val displayName: String,
    val url: String,
)

/** One declared lx source (`wy`, `tx`, …) from `lx.send('inited', …)`. */
data class LXSourceDeclaration(
    val actions: List<String> = emptyList(),
    val qualitys: List<String> = emptyList(),
)

/**
 * Playback quality keys shared with iOS `AudioQuality` raw values, trimmed
 * to what the plugin layer needs. The coordinator maps the app's quality
 * setting onto this enum.
 */
enum class PluginQuality(val key: String) {
    STANDARD("standard"),
    HIGHER("higher"),
    EXHIGH("exhigh"),
    LOSSLESS("lossless"),
    HIRES("hires"),
    ;

    companion object {
        fun fromKey(key: String): PluginQuality =
            entries.firstOrNull { it.key == key } ?: EXHIGH
    }
}

/** Pinely quality → lx-music quality keys, ported from iOS `LXQuality`. */
object LXQuality {
    val ordered = listOf("128k", "192k", "320k", "flac", "flac24bit")

    fun lxQuality(quality: PluginQuality): String = when (quality) {
        PluginQuality.STANDARD -> "128k"
        PluginQuality.HIGHER -> "192k"
        PluginQuality.EXHIGH -> "320k"
        PluginQuality.LOSSLESS -> "flac"
        PluginQuality.HIRES -> "flac24bit"
    }

    /** Best declared quality that does not exceed what the user asked for. */
    fun bestMatch(quality: PluginQuality, declared: List<String>): String {
        val wanted = lxQuality(quality)
        if (declared.isEmpty()) return wanted
        val wantedRank = ordered.indexOf(wanted).takeIf { it >= 0 } ?: ordered.lastIndex
        val candidates = declared.filter { it in ordered }
        if (candidates.isEmpty()) return declared.first()
        val atOrBelow = candidates.filter { ordered.indexOf(it) <= wantedRank }
        if (atOrBelow.isNotEmpty()) return atOrBelow.maxBy { ordered.indexOf(it) }
        return candidates.minBy { ordered.indexOf(it) }
    }
}

// MARK: - Platform capability models
//
// Request/result shapes for multi-platform aggregation, mirroring the iOS
// `Platform*` models. Native plugins answer these as JSON; decoding is
// tolerant (missing fields default, numeric ids accepted as strings).

data class PlatformTrackRef(
    val platformID: String,
    val trackID: String,
    val title: String,
    val artist: String,
    val album: String? = null,
    val durationMs: Long? = null,
    val coverURL: String? = null,
    /** Platform-specific extras, opaque to generic code. */
    val extra: Map<String, String>? = null,
) {
    val id: String get() = "$platformID:$trackID"

    companion object {
        fun fromJson(obj: JSONObject): PlatformTrackRef = PlatformTrackRef(
            platformID = obj.optString("platformID"),
            trackID = obj.optStringOrNumber("trackID"),
            title = obj.optString("title"),
            artist = obj.optString("artist"),
            album = obj.optStringOrNull("album"),
            durationMs = obj.optLongOrNull("durationMS"),
            coverURL = obj.optStringOrNull("coverURL"),
            extra = obj.optJSONObject("extra")?.let { extra ->
                extra.keys().asSequence().associateWith { extra.optString(it) }
            },
        )
    }
}

data class PlatformPlaylistRef(
    val platformID: String,
    val playlistID: String,
    val title: String,
    val coverURL: String? = null,
    val trackCount: Long? = null,
) {
    val id: String get() = "$platformID:$playlistID"

    companion object {
        fun fromJson(obj: JSONObject): PlatformPlaylistRef = PlatformPlaylistRef(
            platformID = obj.optString("platformID"),
            playlistID = obj.optStringOrNumber("playlistID"),
            title = obj.optString("title"),
            coverURL = obj.optStringOrNull("coverURL"),
            trackCount = obj.optLongOrNull("trackCount"),
        )
    }
}

data class PlatformArtistRef(
    val platformID: String,
    val artistID: String,
    val name: String,
    val avatarURL: String? = null,
    val trackCount: Long? = null,
    val albumCount: Long? = null,
) {
    val id: String get() = "$platformID:$artistID"

    companion object {
        fun fromJson(obj: JSONObject): PlatformArtistRef = PlatformArtistRef(
            platformID = obj.optString("platformID"),
            artistID = obj.optStringOrNumber("artistID"),
            name = obj.optString("name"),
            avatarURL = obj.optStringOrNull("avatarURL"),
            trackCount = obj.optLongOrNull("trackCount"),
            albumCount = obj.optLongOrNull("albumCount"),
        )
    }
}

data class PlatformSearchRequest(
    val keyword: String,
    val page: Int = 1,
    val pageSize: Int = 30,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("keyword", keyword)
        .put("page", page)
        .put("pageSize", pageSize)
}

data class PlatformSearchResult(
    val tracks: List<PlatformTrackRef> = emptyList(),
    val playlists: List<PlatformPlaylistRef> = emptyList(),
    val artists: List<PlatformArtistRef> = emptyList(),
    /** Albums ride as playlist refs with playlistID "album:<id>". */
    val albums: List<PlatformPlaylistRef> = emptyList(),
    val hasMore: Boolean = false,
) {
    companion object {
        fun fromJson(obj: JSONObject): PlatformSearchResult = PlatformSearchResult(
            tracks = obj.optObjectList("tracks").map(PlatformTrackRef::fromJson),
            playlists = obj.optObjectList("playlists").map(PlatformPlaylistRef::fromJson),
            artists = obj.optObjectList("artists").map(PlatformArtistRef::fromJson),
            albums = obj.optObjectList("albums").map(PlatformPlaylistRef::fromJson),
            hasMore = obj.optBoolean("hasMore"),
        )
    }
}

data class PlatformPlaylistRequest(
    val playlistID: String,
    val page: Int = 1,
    val pageSize: Int = 100,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("playlistID", playlistID)
        .put("page", page)
        .put("pageSize", pageSize)
}

data class PlatformPlaylistResult(
    val playlist: PlatformPlaylistRef? = null,
    val tracks: List<PlatformTrackRef> = emptyList(),
    val hasMore: Boolean = false,
) {
    companion object {
        fun fromJson(obj: JSONObject): PlatformPlaylistResult = PlatformPlaylistResult(
            playlist = obj.optJSONObject("playlist")?.let(PlatformPlaylistRef::fromJson),
            tracks = obj.optObjectList("tracks").map(PlatformTrackRef::fromJson),
            hasMore = obj.optBoolean("hasMore"),
        )
    }
}

data class PlatformComment(
    val commentID: String,
    val author: String,
    val avatarURL: String? = null,
    val content: String,
    val likedCount: Long = 0,
    /** Milliseconds since 1970, matching the NetEase comment shape. */
    val timeMs: Long? = null,
) {
    val id: String get() = commentID

    companion object {
        fun fromJson(obj: JSONObject): PlatformComment = PlatformComment(
            commentID = obj.optStringOrNumber("commentID")
                .ifEmpty { java.util.UUID.randomUUID().toString() },
            author = obj.optString("author"),
            avatarURL = obj.optStringOrNull("avatarURL"),
            content = obj.optString("content"),
            likedCount = obj.optLong("likedCount"),
            timeMs = obj.optLongOrNull("timeMS"),
        )
    }
}

data class PlatformCommentsRequest(
    val trackID: String,
    val page: Int = 1,
    val pageSize: Int = 20,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("trackID", trackID)
        .put("page", page)
        .put("pageSize", pageSize)
}

data class PlatformCommentsResult(
    val comments: List<PlatformComment> = emptyList(),
    val total: Long = 0,
    val hasMore: Boolean = false,
) {
    companion object {
        fun fromJson(obj: JSONObject): PlatformCommentsResult {
            val comments = obj.optObjectList("comments").map(PlatformComment::fromJson)
            return PlatformCommentsResult(
                comments = comments,
                total = if (obj.has("total")) obj.optLong("total") else comments.size.toLong(),
                hasMore = obj.optBoolean("hasMore"),
            )
        }
    }
}

data class PlatformLyricsRequest(
    val trackID: String,
    val title: String,
    val artist: String,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("trackID", trackID)
        .put("title", title)
        .put("artist", artist)
}

data class PlatformLyricsResult(
    /** LRC lyric text. */
    val lyric: String,
    val translation: String? = null,
    /** Word-by-word timing in NetEase `yrc` shape, when provided. */
    val verbatim: String? = null,
) {
    companion object {
        fun fromJson(obj: JSONObject): PlatformLyricsResult = PlatformLyricsResult(
            lyric = obj.optString("lyric"),
            translation = obj.optStringOrNull("translation"),
            verbatim = obj.optStringOrNull("verbatim"),
        )
    }
}

// MARK: - Tolerant JSON helpers (shared by the plugin layer)

internal fun JSONObject.optStringOrNull(key: String): String? =
    if (isNull(key)) null else optString(key).takeIf { it.isNotEmpty() }

internal fun JSONObject.optStringOrNumber(key: String): String = when {
    isNull(key) -> ""
    optString(key).isNotEmpty() -> optString(key)
    has(key) -> optLong(key).toString()
    else -> ""
}

internal fun JSONObject.optLongOrNull(key: String): Long? =
    if (isNull(key) || !has(key)) null else optLong(key)

internal fun JSONObject.optObjectList(key: String): List<JSONObject> {
    val array = optJSONArray(key) ?: return emptyList()
    return buildList {
        for (i in 0 until array.length()) {
            array.optJSONObject(i)?.let { add(it) }
        }
    }
}
