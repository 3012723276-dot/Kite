package dev.yuxinqiao.kumone.data.qq

import android.content.Context
import android.content.SharedPreferences
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.MusicPlatform
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * QQ account slots + session persistence in its own SharedPreferences
 * file (iOS: PlatformAccountStore keychain slots + PlatformAccountProfile
 * local edits). Rules carried over from iOS:
 * - Many QQ accounts may be signed in at once; a new login upserts by
 *   uin and never evicts another slot.
 * - One active account; switching only changes the active id.
 * - Custom nickname/avatar (long-press edit) are local-only, stored
 *   per slot, never uploaded; deleting a slot clears its edits.
 * - Deleting a slot is local only (no server logout), like iOS.
 *
 * Cookies live only here; they must never enter logs or reports.
 */
class QQSessionStore(context: Context) {

    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** One stored slot: shared [AccountSlot] fields + credential + membership. */
    data class StoredSlot(
        val id: String, // digits-only uin
        val cookie: String,
        val nickname: String,
        val avatarUrl: String? = null,
        val customNickname: String? = null,
        val customAvatarUri: String? = null,
        val membership: QQMembershipInfo? = null,
    ) {
        fun toAccountSlot(active: Boolean): AccountSlot = AccountSlot(
            id = id,
            platform = MusicPlatform.QQ,
            nickname = nickname,
            avatarUrl = avatarUrl,
            customNickname = customNickname,
            customAvatarUri = customAvatarUri,
            active = active,
        )
    }

    @Synchronized
    fun slots(): List<StoredSlot> {
        val raw = prefs.getString(KEY_SLOTS, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { i ->
                val o = array.optJSONObject(i) ?: return@mapNotNull null
                val id = o.optString("id").ifEmpty { return@mapNotNull null }
                val cookie = o.optString("cookie").ifEmpty { return@mapNotNull null }
                StoredSlot(
                    id = id,
                    cookie = cookie,
                    nickname = o.optString("nickname").ifEmpty { "QQ音乐账号" },
                    avatarUrl = o.optString("avatarUrl").ifEmpty { null },
                    customNickname = o.optString("customNickname").ifEmpty { null },
                    customAvatarUri = o.optString("customAvatarUri").ifEmpty { null },
                    membership = o.optJSONObject("membership")?.let { m ->
                        val kind = QQMembership.entries.firstOrNull { it.name == m.optString("kind") }
                        kind?.let {
                            QQMembershipInfo(
                                it,
                                m.optInt("level", 0).takeIf { level -> level > 0 },
                            )
                        }
                    },
                )
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    @Synchronized
    private fun saveSlots(slots: List<StoredSlot>) {
        val array = JSONArray()
        for (slot in slots) {
            val o = JSONObject()
                .put("id", slot.id)
                .put("cookie", slot.cookie)
                .put("nickname", slot.nickname)
            slot.avatarUrl?.let { o.put("avatarUrl", it) }
            slot.customNickname?.let { o.put("customNickname", it) }
            slot.customAvatarUri?.let { o.put("customAvatarUri", it) }
            slot.membership?.let { m ->
                o.put(
                    "membership",
                    JSONObject().put("kind", m.kind.name).put("level", m.level ?: 0),
                )
            }
            array.put(o)
        }
        // commit(), not apply(): the cookie is the login. apply() is
        // async on disk, so a process kill right after QR login could
        // lose the slot and the next launch would show no playlists
        // for an account the user just signed in (iOS keychain is
        // synchronous). The file is tiny.
        prefs.edit().putString(KEY_SLOTS, array.toString()).commit()
    }

    fun accountSlots(): List<AccountSlot> {
        val activeId = activeSlotId()
        return slots().map { it.toAccountSlot(active = it.id == activeId) }
    }

    fun activeSlotId(): String? =
        prefs.getString(KEY_ACTIVE_ID, null)?.takeIf { id -> slots().any { it.id == id } }
            ?: slots().firstOrNull()?.id

    fun activeSlot(): StoredSlot? {
        val id = activeSlotId() ?: return null
        return slots().firstOrNull { it.id == id }
    }

    /** Active account's cookie header, or null when signed out. */
    fun activeCookie(): String? = activeSlot()?.cookie

    /** Active account's digits-only uin, or null when signed out. */
    fun activeUin(): String? = activeSlot()?.id

    /**
     * Insert or refresh a login slot and make it active. An existing
     * slot with the same uin keeps its local custom nickname/avatar;
     * other accounts are untouched (never evicted).
     */
    @Synchronized
    fun upsertLogin(
        cookie: String,
        nickname: String,
        avatarUrl: String? = null,
        membership: QQMembershipInfo? = null,
    ): StoredSlot {
        val uin = QQHttp.parseUin(cookie)
            ?: throw QQException.BadResponse("QQ登录态缺少 uin")
        val existing = slots()
        val previous = existing.firstOrNull { it.id == uin }
        val slot = StoredSlot(
            id = uin,
            cookie = cookie,
            nickname = nickname.ifBlank { previous?.nickname ?: "QQ音乐账号" },
            avatarUrl = avatarUrl ?: previous?.avatarUrl,
            customNickname = previous?.customNickname,
            customAvatarUri = previous?.customAvatarUri,
            membership = membership ?: previous?.membership,
        )
        saveSlots(existing.filter { it.id != uin } + slot)
        prefs.edit().putString(KEY_ACTIVE_ID, uin).commit()
        return slot
    }

    /** Refresh profile fields of a slot without touching its cookie/edits. */
    @Synchronized
    fun updateProfile(
        id: String,
        nickname: String? = null,
        avatarUrl: String? = null,
        membership: QQMembershipInfo? = null,
        clearMembership: Boolean = false,
    ) {
        val updated = slots().map { slot ->
            if (slot.id != id) slot else slot.copy(
                nickname = nickname?.takeIf { it.isNotBlank() } ?: slot.nickname,
                avatarUrl = avatarUrl ?: slot.avatarUrl,
                membership = if (clearMembership) null else membership ?: slot.membership,
            )
        }
        saveSlots(updated)
    }

    @Synchronized
    fun setActive(id: String): Boolean {
        if (slots().none { it.id == id }) return false
        prefs.edit().putString(KEY_ACTIVE_ID, id).commit()
        return true
    }

    /** Local-only delete (no server logout); clears the slot's local edits. */
    @Synchronized
    fun removeSlot(id: String) {
        val remaining = slots().filter { it.id != id }
        saveSlots(remaining)
        if (prefs.getString(KEY_ACTIVE_ID, null) == id) {
            val next = remaining.firstOrNull()?.id
            prefs.edit().apply {
                if (next == null) remove(KEY_ACTIVE_ID) else putString(KEY_ACTIVE_ID, next)
            }.commit()
        }
    }

    /** Long-press edit: local-only custom nickname/avatar (null clears). */
    @Synchronized
    fun setCustomProfile(id: String, customNickname: String?, customAvatarUri: String?) {
        val updated = slots().map { slot ->
            if (slot.id != id) slot else slot.copy(
                customNickname = customNickname?.takeIf { it.isNotBlank() },
                customAvatarUri = customAvatarUri?.takeIf { it.isNotBlank() },
            )
        }
        saveSlots(updated)
    }

    // ---- Playback / report device state (iOS UserDefaults equivalents) ----

    /** Persistent random guid; QQ binds the issued vkey to it. */
    fun vkeyGuid(): String {
        prefs.getString(KEY_GUID, null)?.let { return it }
        val guid = (100_000_000..999_999_999).random().toString()
        prefs.edit().putString(KEY_GUID, guid).apply()
        return guid
    }

    /** Last issued vkey per songMid (bounded), for the listening-time report. */
    @Synchronized
    fun cacheVkey(songMid: String, vkey: String?) {
        if (vkey.isNullOrEmpty()) return
        val cache = vkeyCache().toMutableMap()
        cache[songMid] = vkey
        while (cache.size > 200) {
            val victim = cache.keys.firstOrNull { it != songMid } ?: break
            cache.remove(victim)
        }
        prefs.edit().putString(KEY_VKEY_CACHE, JSONObject(cache as Map<*, *>).toString()).apply()
    }

    fun cachedVkey(songMid: String): String? = vkeyCache()[songMid]?.ifEmpty { null }

    private fun vkeyCache(): Map<String, String> {
        val raw = prefs.getString(KEY_VKEY_CACHE, null) ?: return emptyMap()
        return try {
            val o = JSONObject(raw)
            o.keys().asSequence().associateWith { o.optString(it) }
        } catch (e: Exception) {
            emptyMap()
        }
    }

    /** Persistent Android device identity for the imusic_tj report comm. */
    data class AndroidDevice(
        val openUDID: String,
        val openUDID2: String,
        val androidID: String,
        val model: String = "Pixel 8",
        val osVersion: String = "14",
    )

    fun androidDevice(): AndroidDevice {
        fun persisted(key: String, length: Int): String {
            prefs.getString(key, null)?.takeIf { it.isNotEmpty() }?.let { return it }
            val value = UUID.randomUUID().toString().replace("-", "").lowercase().take(length)
            prefs.edit().putString(key, value).apply()
            return value
        }
        return AndroidDevice(
            openUDID = persisted("qqAndroidOpenUDID", 32),
            openUDID2 = persisted("qqAndroidOpenUDID2", 32),
            androidID = persisted("qqAndroidAid", 16),
        )
    }

    /** Cached GetSession uid/sid for one uin (24h), iOS qqAndroidSession. */
    data class AndroidSession(val uid: String, val sid: String)

    fun cachedAndroidSession(uin: String): AndroidSession? {
        if (prefs.getString("qqAndroidSessionUin", null) != uin) return null
        val uid = prefs.getString("qqAndroidSessionUID", null)?.ifEmpty { null } ?: return null
        val sid = prefs.getString("qqAndroidSessionSID", null)?.ifEmpty { null } ?: return null
        val at = prefs.getLong("qqAndroidSessionAt", 0L)
        if (System.currentTimeMillis() / 1000 - at >= 86_400) return null
        return AndroidSession(uid, sid)
    }

    fun saveAndroidSession(uin: String, session: AndroidSession) {
        prefs.edit()
            .putString("qqAndroidSessionUin", uin)
            .putString("qqAndroidSessionUID", session.uid)
            .putString("qqAndroidSessionSID", session.sid)
            .putLong("qqAndroidSessionAt", System.currentTimeMillis() / 1000)
            .apply()
    }

    /** Raw string slot for the play-report outbox (QQPlayReporter owns the shape). */
    fun rawString(key: String): String? = prefs.getString(key, null)

    fun putRawString(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    companion object {
        private const val PREFS_NAME = "pinely_qq_accounts"
        private const val KEY_SLOTS = "qqmusic-accounts"
        private const val KEY_ACTIVE_ID = "qqmusic-active-account"
        private const val KEY_GUID = "qqmusicVkeyGuid"
        private const val KEY_VKEY_CACHE = "qqVkeyCache.v1"
    }
}
