package dev.yuxinqiao.kumone.data

/**
 * Maps a failure to a sentence that may reach the screen. Our own
 * exceptions already carry plain Chinese messages and pass through;
 * platform/network/parser exceptions (UnknownHostException, JSON
 * errors, HTTP plumbing…) carry English internals and are replaced by
 * [fallback]. The raw error still belongs in the log — callers log it
 * before mapping, exactly like PinelyApp.humanError does for its pages.
 */
fun userFacingMessage(error: Throwable?, fallback: String): String {
    val message = error?.message?.trim().orEmpty()
    if (message.isEmpty()) return fallback
    // A message written for the user contains Chinese; an English-only
    // message is an internal detail (host names, offsets, class names).
    val hasChinese = message.any { it in '\u4e00'..'\u9fff' }
    return if (hasChinese) message else fallback
}
