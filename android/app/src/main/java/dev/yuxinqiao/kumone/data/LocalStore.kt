package dev.yuxinqiao.kumone.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Local persistence for Pinely Android Beta1 (SharedPreferences + JSON, no new
 * dependencies). Covers favorites, recent plays, queue snapshot, settings
 * (常用音乐软件 / 查看音源 order+switches), and multi-account slots with
 * local-only custom nickname/avatar. Credentials themselves stay in each
 * platform client's own session store, never here.
 */
class LocalStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("pinely-local", Context.MODE_PRIVATE)

    // ---- favorites ----
    fun favorites(): List<Track> = readTracks(KEY_FAVORITES)

    fun isFavorite(track: Track): Boolean = favorites().any { it.key == track.key }

    /** Returns true if the track is now a favorite. */
    fun toggleFavorite(track: Track): Boolean {
        val current = favorites().toMutableList()
        val existing = current.indexOfFirst { it.key == track.key }
        return if (existing >= 0) {
            current.removeAt(existing)
            writeTracks(KEY_FAVORITES, current)
            false
        } else {
            current.add(0, track)
            writeTracks(KEY_FAVORITES, current)
            true
        }
    }

    // ---- recent plays ----
    fun recentPlays(): List<Track> = readTracks(KEY_RECENT)

    fun recordRecent(track: Track) {
        val current = recentPlays().filterNot { it.key == track.key }.toMutableList()
        current.add(0, track)
        writeTracks(KEY_RECENT, current.take(200))
    }

    // ---- queue snapshot ----
    fun saveQueue(tracks: List<Track>, index: Int) {
        writeTracks(KEY_QUEUE, tracks)
        prefs.edit().putInt(KEY_QUEUE_INDEX, index).apply()
    }

    fun savedQueue(): Pair<List<Track>, Int> =
        readTracks(KEY_QUEUE) to prefs.getInt(KEY_QUEUE_INDEX, 0)

    // ---- settings ----
    /** 常用音乐软件: only decides which platform's library shows first.
     *  It must never influence playback-source order (iOS rule). */
    var commonPlatform: MusicPlatform
        get() = runCatching {
            MusicPlatform.valueOf(prefs.getString(KEY_COMMON_PLATFORM, null) ?: "")
        }.getOrDefault(MusicPlatform.NETEASE)
        set(value) {
            prefs.edit().putString(KEY_COMMON_PLATFORM, value.name).apply()
        }

    fun audioSources(): List<AudioSourceItem> {
        val raw = prefs.getString(KEY_AUDIO_SOURCES, null) ?: return AudioSources.defaults
        val saved = runCatching {
            val array = JSONArray(raw)
            List(array.length()) { i ->
                val obj = array.getJSONObject(i)
                AudioSourceItem(
                    id = obj.getString("id"),
                    name = obj.getString("name"),
                    locked = obj.optBoolean("locked"),
                    enabled = obj.optBoolean("enabled", true),
                    note = obj.optString("note").takeIf { it.isNotBlank() },
                )
            }
        }.getOrDefault(emptyList())
        if (saved.isEmpty()) return AudioSources.defaults
        // Merge in any default rows the saved list lacks (added by a
        // newer build), mirroring iOS `normalizedAudioSourceOrder`:
        // saved rows keep their exact order/state — a user-sorted list
        // is never reset — and each missing row slots in before
        // 酷狗/酷我, which itself appends last when missing.
        val merged = saved.toMutableList()
        for (row in AudioSources.defaults) {
            if (merged.any { it.id == row.id }) continue
            val kugouIndex = merged.indexOfFirst {
                it.id == AudioSources.KUGOU_KUWO_ID
            }
            if (row.id != AudioSources.KUGOU_KUWO_ID && kugouIndex >= 0) {
                merged.add(kugouIndex, row)
            } else {
                merged.add(row)
            }
        }
        return merged
    }

    fun saveAudioSources(items: List<AudioSourceItem>) {
        val array = JSONArray()
        items.forEach { item ->
            array.put(
                JSONObject()
                    .put("id", item.id)
                    .put("name", item.name)
                    .put("locked", item.locked)
                    // Locked rows can never be switched off.
                    .put("enabled", if (item.locked) true else item.enabled)
                    .put("note", item.note ?: ""),
            )
        }
        prefs.edit().putString(KEY_AUDIO_SOURCES, array.toString()).apply()
    }

    // ---- account slots ----
    fun accountSlots(platform: MusicPlatform? = null): List<AccountSlot> {
        val raw = prefs.getString(KEY_ACCOUNTS, null) ?: return emptyList()
        val all = runCatching {
            val array = JSONArray(raw)
            List(array.length()) { i ->
                val obj = array.getJSONObject(i)
                AccountSlot(
                    id = obj.getString("id"),
                    platform = MusicPlatform.valueOf(obj.getString("platform")),
                    nickname = obj.optString("nickname"),
                    avatarUrl = obj.optString("avatarUrl").takeIf { it.isNotBlank() },
                    customNickname = obj.optString("customNickname").takeIf { it.isNotBlank() },
                    customAvatarUri = obj.optString("customAvatarUri").takeIf { it.isNotBlank() },
                    active = obj.optBoolean("active"),
                )
            }
        }.getOrDefault(emptyList())
        return if (platform == null) all else all.filter { it.platform == platform }
    }

    /** Insert or update a slot without evicting other accounts. */
    fun upsertAccountSlot(slot: AccountSlot) {
        val all = accountSlots().toMutableList()
        val index = all.indexOfFirst { it.id == slot.id && it.platform == slot.platform }
        if (index >= 0) all[index] = slot else all.add(slot)
        writeAccountSlots(all)
    }

    fun removeAccountSlot(id: String, platform: MusicPlatform) {
        writeAccountSlots(accountSlots().filterNot { it.id == id && it.platform == platform })
    }

    fun setActiveAccount(id: String, platform: MusicPlatform) {
        writeAccountSlots(
            accountSlots().map {
                if (it.platform == platform) it.copy(active = it.id == id) else it
            },
        )
    }

    /** Long-press edit: local-only custom nickname/avatar, never uploaded. */
    fun editAccountProfile(id: String, platform: MusicPlatform, nickname: String?, avatarUri: String?) {
        writeAccountSlots(
            accountSlots().map {
                if (it.id == id && it.platform == platform) {
                    it.copy(
                        customNickname = nickname?.takeIf { name -> name.isNotBlank() },
                        customAvatarUri = avatarUri ?: it.customAvatarUri,
                    )
                } else {
                    it
                }
            },
        )
    }

    private fun writeAccountSlots(slots: List<AccountSlot>) {
        val array = JSONArray()
        slots.forEach { slot ->
            array.put(
                JSONObject()
                    .put("id", slot.id)
                    .put("platform", slot.platform.name)
                    .put("nickname", slot.nickname)
                    .put("avatarUrl", slot.avatarUrl ?: "")
                    .put("customNickname", slot.customNickname ?: "")
                    .put("customAvatarUri", slot.customAvatarUri ?: "")
                    .put("active", slot.active),
            )
        }
        prefs.edit().putString(KEY_ACCOUNTS, array.toString()).apply()
    }

    // ---- track JSON ----
    private fun readTracks(key: String): List<Track> {
        val raw = prefs.getString(key, null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            List(array.length()) { i ->
                val obj = array.getJSONObject(i)
                Track(
                    id = obj.getString("id"),
                    platform = MusicPlatform.valueOf(obj.getString("platform")),
                    title = obj.optString("title"),
                    artists = obj.optString("artists"),
                    album = obj.optString("album"),
                    coverUrl = obj.optString("coverUrl").takeIf { it.isNotBlank() },
                    durationMs = obj.optLong("durationMs"),
                    subtitle = obj.optString("subtitle").takeIf { it.isNotBlank() },
                    grey = obj.optBoolean("grey"),
                    vip = obj.optBoolean("vip"),
                )
            }
        }.getOrDefault(emptyList())
    }

    private fun writeTracks(key: String, tracks: List<Track>) {
        val array = JSONArray()
        tracks.forEach { track ->
            array.put(
                JSONObject()
                    .put("id", track.id)
                    .put("platform", track.platform.name)
                    .put("title", track.title)
                    .put("artists", track.artists)
                    .put("album", track.album)
                    .put("coverUrl", track.coverUrl ?: "")
                    .put("durationMs", track.durationMs)
                    .put("subtitle", track.subtitle ?: "")
                    .put("grey", track.grey)
                    .put("vip", track.vip),
            )
        }
        prefs.edit().putString(key, array.toString()).apply()
    }

    private companion object {
        const val KEY_FAVORITES = "favorites"
        const val KEY_RECENT = "recent"
        const val KEY_QUEUE = "queue"
        const val KEY_QUEUE_INDEX = "queue_index"
        const val KEY_COMMON_PLATFORM = "common_platform"
        const val KEY_AUDIO_SOURCES = "audio_sources"
        const val KEY_ACCOUNTS = "account_slots"
    }
}
