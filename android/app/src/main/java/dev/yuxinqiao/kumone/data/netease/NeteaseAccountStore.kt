package dev.yuxinqiao.kumone.data.netease

import android.content.Context
import android.content.SharedPreferences
import dev.yuxinqiao.kumone.data.AccountSlot
import dev.yuxinqiao.kumone.data.MusicPlatform
import org.json.JSONArray
import org.json.JSONObject

/**
 * NetEase account slots with their cookie jars, mirroring
 * SodaSessionStore / QQSessionStore semantics (iOS PlatformAccountStore):
 * - many accounts may be signed in at once; a new login upserts its own
 *   slot and never evicts another account;
 * - the active slot's cookie jar is the one copied into the shared
 *   `netease-session` jar that the Rust UniFFI core reads per request
 *   (the core itself is stateless: every builder takes a cookie map,
 *   there is no core-side login to switch);
 * - custom nickname/avatar are local-only overrides, never uploaded;
 * - deleting a slot only removes local state (no server logout).
 *
 * The UI slot list lives in LocalStore (no credentials there, by
 * design); this store is the credential side. NeteaseRepository keeps
 * the two in sync: it captures the jar into a slot after login/account
 * fetch, and before each request it follows the LocalStore active flag
 * so 账号切换 / 删除 in the accounts page actually swaps the jar the
 * Rust core sees instead of only flipping a UI flag.
 *
 * Cookies sit in app-private SharedPreferences (MODE_PRIVATE), same as
 * the existing `netease-session` jar and the QQ/汽水 stores.
 */
class NeteaseAccountStore(context: Context) {

    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** One saved login slot; the cookie jar never leaves this class
     *  except into the shared session jar. */
    data class SavedAccount(
        val id: String,
        val cookies: Map<String, String>,
        val nickname: String = "",
        val avatarUrl: String? = null,
        val customNickname: String? = null,
        val customAvatarUri: String? = null,
    )

    @Synchronized
    fun accounts(): List<SavedAccount> {
        val raw = prefs.getString(KEY_ACCOUNTS, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val id = obj.optString("id")
                    val cookies = decodeCookies(obj.optJSONObject("cookies"))
                    if (id.isEmpty() || cookies.isEmpty()) continue
                    add(
                        SavedAccount(
                            id = id,
                            cookies = cookies,
                            nickname = obj.optString("nickname"),
                            avatarUrl = obj.optString("avatarUrl").ifEmpty { null },
                            customNickname = obj.optString("customNickname")
                                .ifEmpty { null },
                            customAvatarUri = obj.optString("customAvatarUri")
                                .ifEmpty { null },
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveAccounts(accounts: List<SavedAccount>) {
        val array = JSONArray()
        for (account in accounts) {
            val cookies = JSONObject()
            account.cookies.forEach { (name, value) -> cookies.put(name, value) }
            array.put(
                JSONObject()
                    .put("id", account.id)
                    .put("cookies", cookies)
                    .put("nickname", account.nickname)
                    .put("avatarUrl", account.avatarUrl ?: "")
                    .put("customNickname", account.customNickname ?: "")
                    .put("customAvatarUri", account.customAvatarUri ?: ""),
            )
        }
        prefs.edit().putString(KEY_ACCOUNTS, array.toString()).apply()
    }

    private fun decodeCookies(obj: JSONObject?): Map<String, String> {
        if (obj == null) return emptyMap()
        return buildMap {
            val keys = obj.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val value = obj.optString(key)
                if (key.isNotEmpty() && value.isNotEmpty()) put(key, value)
            }
        }
    }

    /**
     * Captures [cookies] as slot [id] and makes it active. Other
     * accounts stay signed in. A jar without MUSIC_U is not a login and
     * is ignored (returns false), so anonymous jars never become slots.
     */
    @Synchronized
    fun upsertAccount(
        id: String,
        cookies: Map<String, String>,
        nickname: String = "",
        avatarUrl: String? = null,
    ): Boolean {
        if (id.isEmpty() || cookies["MUSIC_U"].isNullOrBlank()) return false
        val existing = accounts()
        val previous = existing.firstOrNull { it.id == id }
        val merged = SavedAccount(
            id = id,
            cookies = cookies,
            nickname = nickname.ifEmpty { previous?.nickname ?: "" },
            avatarUrl = avatarUrl ?: previous?.avatarUrl,
            customNickname = previous?.customNickname,
            customAvatarUri = previous?.customAvatarUri,
        )
        saveAccounts(existing.filter { it.id != id } + merged)
        prefs.edit().putString(KEY_ACTIVE_ID, id).apply()
        return true
    }

    /** Refreshes the active slot's jar after Set-Cookie absorption, so a
     *  later switch back restores the freshest cookies, not stale ones. */
    @Synchronized
    fun refreshActiveCookies(cookies: Map<String, String>) {
        if (cookies["MUSIC_U"].isNullOrBlank()) return
        val active = activeAccount() ?: return
        // A different MUSIC_U means a new login is landing in the shared
        // jar (adding another account); never overwrite the old slot.
        if (cookies["MUSIC_U"] != active.cookies["MUSIC_U"]) return
        if (active.cookies == cookies) return
        saveAccounts(
            accounts().map {
                if (it.id == active.id) it.copy(cookies = cookies) else it
            },
        )
    }

    /** Local-only custom nickname/avatar (long-press edit); null clears. */
    @Synchronized
    fun setCustomProfile(id: String, customNickname: String?, customAvatarUri: String?) {
        val all = accounts()
        if (all.none { it.id == id }) return
        saveAccounts(
            all.map {
                if (it.id == id) {
                    it.copy(
                        customNickname = customNickname?.ifBlank { null },
                        customAvatarUri = customAvatarUri?.ifBlank { null },
                    )
                } else {
                    it
                }
            },
        )
    }

    /** Removes one slot locally; if it was active, the next slot becomes
     *  active. Returns the promoted slot id, or null when none remain. */
    @Synchronized
    fun removeAccount(id: String): String? {
        val remaining = accounts().filter { it.id != id }
        saveAccounts(remaining)
        if (activeAccountId() == id) {
            val next = remaining.lastOrNull()?.id
            val editor = prefs.edit()
            if (next == null) {
                editor.remove(KEY_ACTIVE_ID)
            } else {
                editor.putString(KEY_ACTIVE_ID, next)
            }
            editor.apply()
            return next
        }
        return activeAccountId()
    }

    fun activeAccountId(): String? = prefs.getString(KEY_ACTIVE_ID, null)

    /** Makes [id] the active slot; false when no such slot is saved. */
    @Synchronized
    fun setActiveAccount(id: String): Boolean {
        if (accounts().none { it.id == id }) return false
        prefs.edit().putString(KEY_ACTIVE_ID, id).apply()
        return true
    }

    /** No active slot (logged out / UI has no active flag). Saved slots
     *  stay for a later switch; [activeAccount] then falls back to the
     *  last slot, so callers must check [activeAccountId] for login state. */
    @Synchronized
    fun clearActiveAccount() {
        prefs.edit().remove(KEY_ACTIVE_ID).apply()
    }

    fun activeAccount(): SavedAccount? {
        val all = accounts()
        val activeId = activeAccountId()
        return all.firstOrNull { it.id == activeId } ?: all.lastOrNull()
    }

    /** Shared-model view of the slots for the account switcher UI. */
    fun accountSlots(): List<AccountSlot> {
        val activeId = activeAccount()?.id
        return accounts().map { account ->
            AccountSlot(
                id = account.id,
                platform = MusicPlatform.NETEASE,
                nickname = account.nickname.ifEmpty { "网易云账号" },
                avatarUrl = account.avatarUrl,
                customNickname = account.customNickname,
                customAvatarUri = account.customAvatarUri,
                active = account.id == activeId,
            )
        }
    }

    private companion object {
        const val PREFS_NAME = "netease-accounts"
        const val KEY_ACCOUNTS = "accounts"
        const val KEY_ACTIVE_ID = "active_id"
    }
}
