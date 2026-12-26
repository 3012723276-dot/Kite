package dev.yuxinqiao.kumone.data.soda

import dev.yuxinqiao.kumone.data.MusicPlatform
import dev.yuxinqiao.kumone.data.Playlist
import dev.yuxinqiao.kumone.data.Track
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * Tolerant Luna payload parsers, ported from the pure-parser section of
 * iOS SodaMusicClient. Luna wraps entities in result_groups / entity /
 * track envelopes whose nesting shifts between releases, so collectors
 * walk the whole tree and recognise shapes instead of fixed paths.
 * Every function is pure over bytes so shapes can be unit-tested.
 */
internal object SodaParsers {

    private const val MAX_DEPTH = 24

    // ---- small JSON helpers ----

    fun parseRoot(data: ByteArray): Any? = try {
        val text = String(data, Charsets.UTF_8).trim()
        when {
            text.startsWith("{") -> JSONObject(text)
            text.startsWith("[") -> JSONArray(text)
            else -> null
        }
    } catch (_: Exception) {
        null
    }

    fun str(dict: JSONObject, vararg keys: String): String? {
        for (key in keys) {
            val value = dict.opt(key)
            if (value is String && value.isNotEmpty()) return value
        }
        return null
    }

    fun idStr(dict: JSONObject, vararg keys: String): String? {
        for (key in keys) {
            when (val value = dict.opt(key)) {
                is String -> if (value.isNotEmpty()) return value
                is Number -> return numberToId(value)
            }
        }
        return null
    }

    /** JSON numbers for 19-digit ids arrive as Long/Double; keep them exact. */
    private fun numberToId(value: Number): String = when (value) {
        is Double, is Float -> {
            val d = value.toDouble()
            if (d == Math.floor(d) && !d.isInfinite()) d.toLong().toString() else value.toString()
        }
        else -> value.toString()
    }

    fun intValue(dict: JSONObject, vararg keys: String): Long? {
        for (key in keys) {
            when (val value = dict.opt(key)) {
                is Number -> return value.toLong()
                is String -> value.toLongOrNull()?.let { return it }
            }
        }
        return null
    }

    fun statusCode(data: ByteArray): Int? {
        val root = parseRoot(data) as? JSONObject ?: return null
        return (root.opt("status_code") as? Number)?.toInt()
    }

    fun statusInfoMessage(data: ByteArray): String? {
        val root = parseRoot(data) as? JSONObject ?: return null
        when (val info = root.opt("status_info")) {
            is String -> if (info.isNotEmpty()) return info
            is JSONObject -> {
                str(info, "message", "msg", "status_msg", "desc")?.let { return it }
                (info.opt("code") as? Number)?.let { return "code=${it.toInt()}" }
            }
        }
        return null
    }

    private fun walk(node: Any?, depth: Int, visit: (JSONObject) -> Boolean) {
        if (depth > MAX_DEPTH) return
        when (node) {
            is JSONObject -> {
                if (visit(node)) return // consumed; do not descend
                val keys = node.keys()
                while (keys.hasNext()) walk(node.opt(keys.next()), depth + 1, visit)
            }
            is JSONArray -> for (i in 0 until node.length()) walk(node.opt(i), depth + 1, visit)
        }
    }

    // ---- cover images ----

    /**
     * Luna image envelope: url_cover {uri, urls: [prefix], template_prefix}
     * where the playable cover is prefix + uri + crop suffix; other
     * envelopes carry complete urls in url_list.
     */
    fun lunaImageUrl(cover: JSONObject): String? {
        for (listKey in listOf("url_list", "urls")) {
            val list = cover.optJSONArray(listKey) ?: continue
            for (i in 0 until list.length()) {
                val value = list.optString(i)
                if (value.startsWith("https://") && !value.endsWith("/img/")) return value
            }
        }
        val uri = cover.optString("uri")
        val prefix = cover.optJSONArray("urls")?.optString(0) ?: ""
        if (uri.isEmpty() || !prefix.startsWith("https://")) return null
        val template = cover.optString("template_prefix").ifEmpty { "tplv-b829550vbb" }
        return "$prefix$uri~$template-crop-center:300:300.jpeg"
    }

    fun coverUrl(dict: JSONObject?): String? {
        if (dict == null) return null
        for (key in listOf("url_cover", "cover", "cover_url", "pic_url", "album_pic", "url_avatar")) {
            when (val value = dict.opt(key)) {
                is JSONObject -> lunaImageUrl(value)?.let { return it }
                is String -> if (value.startsWith("https://") && !value.endsWith("/img/")) return value
            }
        }
        return null
    }

    // ---- tracks ----

    private fun mediaTypeValue(dict: JSONObject, vararg keys: String): String? {
        for (key in keys) {
            when (val value = dict.opt(key)) {
                is String -> if (value.isNotEmpty()) return value
                is Number -> return numberToId(value)
            }
        }
        return null
    }

    fun artistNames(dict: JSONObject): List<String> {
        dict.optJSONArray("artists")?.let { artists ->
            val names = buildList {
                for (i in 0 until artists.length()) {
                    artists.optJSONObject(i)?.let { str(it, "name")?.let(::add) }
                }
            }
            if (names.isNotEmpty()) return names
        }
        dict.optJSONObject("artist")?.let { artist ->
            str(artist, "name")?.let { return listOf(it) }
        }
        str(dict, "artist_name", "artistName", "singer")?.let { return listOf(it) }
        return emptyList()
    }

    /**
     * One track-shaped dict -> shared Track, unwrapping entity/track/media
     * envelopes and carrying the envelope's real media_type down. Also
     * registers SodaTrackMeta (media type, album/artist ids).
     */
    fun trackFrom(dict: JSONObject, inheritedMediaType: String? = null): Track? {
        val mediaType = mediaTypeValue(dict, "media_type", "mediaType")
            ?: if (dict.has("media_id")) mediaTypeValue(dict, "type") else null
            ?: inheritedMediaType
        for (key in listOf("track", "entity", "media")) {
            dict.optJSONObject(key)?.let { inner ->
                trackFrom(inner, mediaType)?.let { return it }
            }
        }
        val name = str(dict, "name", "title") ?: return null
        val id = idStr(dict, "id", "track_id", "trackId", "media_id", "mediaId") ?: return null
        val artists = artistNames(dict)
        if (artists.isEmpty()) return null
        val album = dict.optJSONObject("album")
        val durationRaw = intValue(dict, "duration", "duration_ms", "durationMs")
        val durationMs = when {
            durationRaw == null -> 0L
            durationRaw < 10_000L -> durationRaw * 1000L
            else -> durationRaw
        }
        val artistIds = buildList {
            dict.optJSONArray("artists")?.let { array ->
                for (i in 0 until array.length()) {
                    array.optJSONObject(i)?.let { idStr(it, "id", "artist_id")?.let(::add) }
                }
            }
        }
        SodaTrackMeta.register(
            id,
            SodaTrackMeta.Meta(
                mediaType = mediaType ?: "track",
                albumId = album?.let { idStr(it, "id", "album_id") },
                artistIds = artistIds,
            ),
        )
        return Track(
            id = id,
            platform = MusicPlatform.SODA,
            title = name,
            artists = artists.joinToString(" / "),
            album = album?.let { str(it, "name", "title") } ?: "",
            coverUrl = coverUrl(album) ?: coverUrl(dict),
            durationMs = durationMs,
        )
    }

    fun collectTracks(root: Any?): List<Track> {
        val tracks = mutableListOf<Track>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val track = trackFrom(dict) ?: return@walk false
            val key = track.id + "|" + SodaTrackMeta.mediaTypeOf(track.id)
            if (seen.add(key)) tracks += track
            true
        }
        return tracks
    }

    // ---- playlists / artists / albums ----

    fun playlistFrom(dict: JSONObject): Playlist? {
        dict.optJSONObject("playlist")?.let { playlistFrom(it)?.let { ref -> return ref } }
        dict.optJSONObject("entity")?.let { playlistFrom(it)?.let { ref -> return ref } }
        val title = str(dict, "title") ?: return null
        val id = idStr(dict, "playlist_id", "playlistId", "id") ?: return null
        val count = intValue(dict, "track_count", "trackCount", "count_tracks", "song_count", "count")
        val cover = coverUrl(dict)
        // A bare id+title is too weak (albums/artists look like that);
        // require a count or a cover, and no artist list (a track).
        if (count == null && cover == null) return null
        if (artistNames(dict).isNotEmpty()) return null
        return Playlist(
            id = id,
            platform = MusicPlatform.SODA,
            name = title,
            coverUrl = cover,
            trackCount = count ?: 0L,
        )
    }

    fun collectPlaylists(root: Any?): List<Playlist> {
        val playlists = mutableListOf<Playlist>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val playlist = playlistFrom(dict) ?: return@walk false
            if (seen.add(playlist.id)) playlists += playlist
            true
        }
        return playlists
    }

    fun collectArtists(root: Any?): List<SodaArtist> {
        val artists = mutableListOf<SodaArtist>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val inner = dict.optJSONObject("artist") ?: return@walk false
            val name = str(inner, "name") ?: return@walk false
            val id = idStr(inner, "id") ?: return@walk false
            if (!inner.has("count_tracks") && !inner.has("url_avatar")) return@walk false
            if (seen.add(id)) {
                artists += SodaArtist(
                    id = id,
                    name = name,
                    avatarUrl = coverUrl(inner),
                    trackCount = intValue(inner, "count_tracks"),
                    albumCount = intValue(inner, "count_albums"),
                )
            }
            true
        }
        return artists
    }

    fun collectAlbums(root: Any?): List<Playlist> {
        val albums = mutableListOf<Playlist>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val inner = dict.optJSONObject("album") ?: return@walk false
            val name = str(inner, "name", "title") ?: return@walk false
            val id = idStr(inner, "id") ?: return@walk false
            // A track's nested album has no artists list and never counts.
            if (artistNames(inner).isEmpty()) return@walk false
            if (seen.add(id)) {
                albums += Playlist(
                    id = "album:$id",
                    platform = MusicPlatform.SODA,
                    name = name,
                    coverUrl = coverUrl(inner),
                    trackCount = intValue(inner, "count_tracks", "track_count") ?: 0L,
                )
            }
            true
        }
        return albums
    }

    fun parseSearch(data: ByteArray): SodaSearchResult {
        val root = parseRoot(data) ?: throw SodaException("汽水音乐接口返回异常")
        return SodaSearchResult(
            tracks = collectTracks(root),
            playlists = collectPlaylists(root),
            artists = collectArtists(root),
            albums = collectAlbums(root),
        )
    }

    fun parseUserPlaylists(data: ByteArray): List<Playlist> {
        val root = parseRoot(data) ?: throw SodaException("汽水音乐接口返回异常")
        return collectPlaylists(root)
    }

    /** Pagination cursor from a playlist-detail envelope. */
    fun nextCursor(data: ByteArray): String? {
        val root = parseRoot(data) as? JSONObject ?: return null
        if (root.optBoolean("has_more", false) != true) return null
        return root.optString("next_cursor").ifEmpty { null }
    }

    // ---- account profile / user id ----

    fun parseUserId(data: ByteArray): String? {
        val root = parseRoot(data) ?: return null
        var found: String? = null
        walk(root, 0) { dict ->
            if (found != null) return@walk true
            idStr(dict, "user_id", "uid")?.let {
                found = it
                return@walk true
            }
            if ((dict.has("nickname") || dict.has("is_luna_user"))) {
                idStr(dict, "id")?.let {
                    found = it
                    return@walk true
                }
            }
            false
        }
        return found
    }

    fun parseAccountProfile(data: ByteArray): SodaAccountProfile? {
        val root = parseRoot(data) as? JSONObject ?: return null
        var nickname: String? = null
        var avatar: String? = null
        var isVip = false
        var vipLevel: Int? = null
        var handle: String? = null
        walk(root, 0) { dict ->
            if (nickname == null) {
                nickname = str(dict, "nickname", "nick_name", "nick", "user_name", "name")
            }
            if (avatar == null) {
                avatar = str(dict, "avatar_url", "avatar", "avatar_thumb", "thumb_url", "head_url", "pic_url")
                    ?.takeIf { it.startsWith("https://") }
                if (avatar == null) {
                    val wrapped = dict.optJSONObject("avatar")
                    val urls = wrapped?.optJSONArray("url_list")
                    if (urls != null && urls.length() > 0) avatar = urls.optString(0).ifEmpty { null }
                }
                if (avatar == null) {
                    for (key in listOf("url_avatar", "avatar")) {
                        dict.optJSONObject(key)?.let { env ->
                            lunaImageUrl(env)?.let {
                                avatar = it
                                return@let
                            }
                        }
                        if (avatar != null) break
                    }
                }
            }
            if (handle == null) handle = str(dict, "unique_id", "douyin_id", "short_id", "display_id")
            if (!isVip) {
                val level = intValue(dict, "vip_level", "member_level", "vipLevel")
                val vipFlag = intValue(dict, "is_vip", "vip_status", "is_member", "member_status") ?: 0L
                if (vipFlag > 0 || (level ?: 0L) > 0L) {
                    isVip = true
                    vipLevel = level?.toInt()
                }
            }
            false
        }
        val name = nickname?.ifEmpty { null } ?: return null
        return SodaAccountProfile(
            nickname = name,
            avatarUrl = avatar,
            isVip = isVip,
            vipLevel = vipLevel,
            accountHandle = handle?.let { "抖音号 $it" },
            userId = parseUserId(data),
        )
    }

    // ---- comments ----

    fun parseComments(data: ByteArray, pageSize: Int): SodaCommentsResult? {
        val root = parseRoot(data) ?: return null
        val comments = mutableListOf<SodaComment>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val content = str(dict, "content", "text", "comment_content")
            val authorDict = dict.optJSONObject("user") ?: dict.optJSONObject("author")
            val author = authorDict?.let { str(it, "nickname", "name", "nick") }
                ?: str(dict, "nickname", "author_name")
            if (!content.isNullOrEmpty() && author != null) {
                val id = idStr(dict, "comment_id", "id", "cid") ?: "$author-${content.hashCode()}"
                if (seen.add(id)) {
                    val rawTime = intValue(dict, "create_time", "time", "created_at") ?: 0L
                    comments += SodaComment(
                        id = id,
                        author = author,
                        avatarUrl = authorDict?.let {
                            str(it, "avatar_url", "avatar")?.takeIf { url -> url.startsWith("https://") }
                                ?: coverUrl(it)
                        },
                        content = content,
                        likedCount = intValue(dict, "digg_count", "like_count", "liked_count") ?: 0L,
                        timeMs = if (rawTime > 10_000_000_000L) rawTime else rawTime * 1000L,
                    )
                }
            }
            false
        }
        if (comments.isEmpty()) return null
        return SodaCommentsResult(
            comments = comments,
            total = comments.size,
            hasMore = comments.size >= pageSize,
        )
    }

    // ---- recent plays ----

    fun parseRecentPlays(data: ByteArray): List<SodaRecentPlay> {
        val root = parseRoot(data) ?: return emptyList()
        val rows = mutableListOf<SodaRecentPlay>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val track = trackFrom(dict) ?: return@walk false
            if (!seen.add(track.id)) return@walk true
            val plays = intValue(dict, "play_count", "playCount", "listen_count", "listenCount")
                ?.takeIf { it > 0 }?.toInt()
            val stamp = intValue(dict, "played_at", "play_time", "last_play_time", "updated_at", "timestamp")
            rows += SodaRecentPlay(
                track = track,
                plays = plays,
                playedAtMs = stamp?.let { if (it > 10_000_000_000L) it else it * 1000L },
            )
            true
        }
        return rows
    }

    /** Rows carrying an explicit play count only; counts are never invented. */
    fun parseRecentPlayCounts(data: ByteArray): List<Pair<Track, Int>> {
        val root = parseRoot(data) ?: return emptyList()
        val rows = mutableListOf<Pair<Track, Int>>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val track = trackFrom(dict) ?: return@walk false
            val plays = intValue(
                dict, "play_count", "playCount", "listen_count", "listenCount", "count",
             )?.takeIf { it > 0 }?.toInt() ?: return@walk false
            if (seen.add(track.id)) rows += track to plays
            true
        }
        return rows.sortedByDescending { it.second }
    }

    // ---- roaming feed ----

    /**
     * Roaming feed payload. PC items nest entity.track_wrapper.track (the
     * tolerant collector finds those); car items nest
     * entity.media.track_entity with base_info / related_info. Null when
     * nothing parseable — e.g. the pc/feed/mode catalog, never songs.
     */
    fun parseRoaming(data: ByteArray): List<Track>? {
        val root = parseRoot(data) ?: return null
        val pcTracks = collectTracks(root)
        if (pcTracks.isNotEmpty()) return pcTracks
        val carTracks = mutableListOf<Track>()
        val seen = HashSet<String>()
        walk(root, 0) { dict ->
            val entity = dict.optJSONObject("track_entity") ?: return@walk false
            val base = entity.optJSONObject("base_info") ?: return@walk true
            val id = idStr(base, "id") ?: return@walk true
            val name = str(base, "name") ?: return@walk true
            val related = entity.optJSONObject("related_info")
            val artists = buildList {
                related?.optJSONArray("artist_links")?.let { links ->
                    for (i in 0 until links.length()) {
                        links.optJSONObject(i)?.let { str(it, "name")?.let(::add) }
                    }
                }
            }
            if (artists.isNotEmpty() && seen.add(id)) {
                val display = entity.optJSONObject("display_info")
                val cover = display?.optJSONObject("cover_url")?.let { lunaImageUrl(it) }
                val mediaType = mediaTypeValue(entity, "media_type", "mediaType")
                    ?: mediaTypeValue(base, "media_type", "mediaType")
                SodaTrackMeta.register(id, SodaTrackMeta.Meta(mediaType = mediaType ?: "track"))
                carTracks += Track(
                    id = id,
                    platform = MusicPlatform.SODA,
                    title = name,
                    artists = artists.joinToString(" / "),
                    album = related?.optJSONObject("album_link")
                        ?.let { str(it, "name") } ?: "",
                    coverUrl = cover,
                    durationMs = intValue(base, "duration_ms") ?: 0L,
                )
            }
            true
        }
        return carTracks.ifEmpty { null }
    }

    // ---- playback stream extraction ----

    /** One resolved stream; playAuth non-null means CENC ciphertext. */
    data class PlayableStream(val url: String, val playAuth: String?)

    fun decodePlayableUrlString(raw: String): String? {
        val text = raw.trim()
        if (text.isEmpty()) return null
        if (text.startsWith("https://") || text.startsWith("http://")) return text
        if (text.startsWith("//")) return "https:$text"
        var base64 = text.replace('-', '+').replace('_', '/')
        while (base64.length % 4 != 0) base64 += "="
        return try {
            val decoded = String(Base64.getDecoder().decode(base64), Charsets.UTF_8).trim()
            if (decoded.startsWith("https://") || decoded.startsWith("http://")) decoded else null
        } catch (_: Exception) {
            null
        }
    }

    private fun findString(node: Any?, keys: List<String>, depth: Int = 0): String? {
        if (depth > MAX_DEPTH) return null
        when (node) {
            is JSONObject -> {
                for (key in keys) {
                    val value = node.opt(key)
                    if (value is String && value.isNotEmpty()) return value
                }
                val iter = node.keys()
                while (iter.hasNext()) {
                    findString(node.opt(iter.next()), keys, depth + 1)?.let { return it }
                }
            }
            is JSONArray -> for (i in 0 until node.length()) {
                findString(node.opt(i), keys, depth + 1)?.let { return it }
            }
        }
        return null
    }

    /**
     * Player-info URL inside a track_v2 payload. Prefers
     * track_player.url_player_info (seo payloads embed other songs, a
     * whole-payload search can return another track's info).
     */
    fun parsePlayerInfoUrl(data: ByteArray): String? {
        val root = parseRoot(data) ?: return null
        if (root is JSONObject) {
            for (container in listOf(root, root.optJSONObject("data"))) {
                val player = container?.optJSONObject("track_player") ?: continue
                val raw = player.optString("url_player_info")
                if (raw.startsWith("https://")) return raw
            }
        }
        return findString(
            root,
            listOf("url_player_info", "URLPlayerInfo", "player_info_url", "urlPlayerInfo"),
        )?.takeIf { it.startsWith("https://") }
    }

    /**
     * Preview markers: track_player pointing at the preview entity
     * (video_model_type=2, or media_id == preview.vid). Duration alone
     * misses previews of short tracks.
     */
    fun previewMarker(data: ByteArray): Boolean {
        val root = parseRoot(data) ?: return false
        var marker = false
        walk(root, 0) { dict ->
            if (marker) return@walk true
            val player = dict.optJSONObject("track_player")
            if (player != null) {
                if ((player.opt("video_model_type") as? Number)?.toInt() == 2) {
                    marker = true
                    return@walk true
                }
                val mediaId = idStr(player, "media_id")
                val preview = dict.optJSONObject("preview")
                val vid = preview?.let { idStr(it, "vid", "id") }
                if (mediaId != null && vid != null && mediaId == vid) {
                    marker = true
                    return@walk true
                }
            }
            false
        }
        return marker
    }

    /**
     * Highest-bitrate MainPlayUrl in any PlayInfoList, with its PlayAuth
     * when CENC-encrypted. An entry with an encryption method but no
     * PlayAuth is unusable; a plain entry beats an encrypted one at the
     * same bitrate.
     */
    fun bestPlayInfoStream(root: Any?): PlayableStream? {
        var bestBitrate = -1
        var best: PlayableStream? = null
        fun consider(entry: JSONObject) {
            val raw = str(entry, "MainPlayUrl", "main_play_url", "BackupPlayUrl", "backup_play_url")
                ?: return
            if (!raw.startsWith("https://")) return
            val playAuth = str(entry, "PlayAuth", "play_auth")?.trim()?.ifEmpty { null }
            val encryption = str(entry, "EncryptionMethod", "encryption_method") ?: ""
            if (playAuth == null && encryption.isNotEmpty()) return
            val bitrate = (intValue(entry, "Bitrate", "bitrate") ?: 0L).toInt()
            val current = best
            if (current != null) {
                if (bitrate < bestBitrate) return
                if (bitrate == bestBitrate && current.playAuth == null) return
            }
            bestBitrate = bitrate
            best = PlayableStream(raw, playAuth)
        }
        walk(root, 0) { dict ->
            for (key in listOf("PlayInfoList", "play_info_list")) {
                dict.optJSONArray(key)?.let { list ->
                    for (i in 0 until list.length()) {
                        list.optJSONObject(i)?.let(::consider)
                    }
                }
            }
            false
        }
        return best
    }

    /**
     * Finds a playable stream in a GetPlayInfo payload: highest-bitrate
     * PlayInfoList entry first; then main_url (plain or base64) only
     * when no spade_a rides beside it (that would be ciphertext without
     * its key); then any real audio-file URL (never the GetPlayInfo API
     * URL itself).
     */
    fun parsePlayableStream(data: ByteArray): PlayableStream? {
        val root = parseRoot(data) ?: return null
        bestPlayInfoStream(root)?.let { return it }
        val hasSpade = findString(root, listOf("spade_a", "PlayAuth", "play_auth")) != null
        if (!hasSpade) {
            findString(root, listOf("main_url", "mainUrl", "MainPlayUrl", "BackupPlayUrl"))
                ?.let { decodePlayableUrlString(it) }
                ?.let { return PlayableStream(it, null) }
        }
        var found: String? = null
        fun scanStrings(node: Any?, depth: Int) {
            if (found != null || depth > MAX_DEPTH) return
            when (node) {
                is JSONObject -> {
                    val iter = node.keys()
                    while (iter.hasNext()) scanStrings(node.opt(iter.next()), depth + 1)
                }
                is JSONArray -> for (i in 0 until node.length()) scanStrings(node.opt(i), depth + 1)
                is String -> {
                    if (node.startsWith("https://")) {
                        val lower = node.lowercase()
                        if ((lower.contains(".m4a") || lower.contains(".mp3")) &&
                            !lower.contains("action=getplayinfo") &&
                            !lower.contains("vod-luna.douyin.com")
                        ) {
                            found = node
                        }
                    }
                }
            }
        }
        scanStrings(root, 0)
        return found?.let { PlayableStream(it, null) }
    }

    /** Plain-URL view: encrypted entries answer null, never ciphertext. */
    fun parsePlayableUrl(data: ByteArray): String? {
        val stream = parsePlayableStream(data) ?: return null
        return if (stream.playAuth == null) stream.url else null
    }

    /** GetPlayInfo duration in seconds, when the payload carries one. */
    fun playInfoDurationSeconds(data: ByteArray): Double? {
        val root = parseRoot(data) ?: return null
        var found: Double? = null
        walk(root, 0) { dict ->
            if (found != null) return@walk true
            if (dict.has("PlayInfoList") || dict.has("MainPlayUrl")) {
                val duration = (dict.opt("Duration") as? Number)?.toDouble()
                if (duration != null && duration > 0) {
                    found = duration
                    return@walk true
                }
            }
            false
        }
        return found
    }

    /**
     * A stream much shorter than the track is a preview clip. Unknown
     * track duration never rejects — short songs are legitimate.
     */
    fun isPreviewDuration(seconds: Double, expectedDurationMs: Long): Boolean {
        if (expectedDurationMs <= 120_000L) return false
        return seconds * 1000.0 < expectedDurationMs * 0.8
    }
}
