package dev.yuxinqiao.kumone.data

import org.json.JSONObject

/**
 * Word-timing (逐字) lyric parsing shared by the three platforms, mirroring
 * iOS `LyricsParser` (Sources/Kite/Core/Models/LyricsParser.swift):
 *
 * - NetEase: `/song/lyric/v1` returns verbatim `yrc`
 *   (`[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word…`) next to `lrc`;
 *   yrc lines win when present, translation merges from `ytlrc`/`tlyric`.
 * - Soda: word tags are converted in `data/soda/SodaLyrics`, which also
 *   emits a yrc-shaped verbatim string; [attachVerbatim] can re-attach it.
 * - QQ: the classic lyric endpoint returns plain LRC (iOS does the same,
 *   no qrc decryption anywhere in the app); when a body nevertheless
 *   carries inline word tags (`<mm:ss.xx>字` enhanced LRC or
 *   `(startMs,durMs,0)字`), [parseInlineWordTags] recovers real timing.
 *
 * Lines without measured words keep `words = emptyList()` and the player
 * spreads the line across its characters as the approximation.
 */
object LyricsTiming {

    private val yrcLineTag = Regex("""^\[(\d+),(\d+)]""")
    private val yrcWordTag = Regex("""\((\d+),(\d+),\d+\)([^(]*)""")

    /** Parses NetEase verbatim `yrc` (also the shape Soda/plugin verbatim
     *  strings use). JSON credit lines at the top don't match the
     *  `[num,num]` head and are skipped, same as iOS. */
    fun parseYrc(yrc: String): List<LyricLine> {
        val lines = mutableListOf<LyricLine>()
        for (raw in yrc.lineSequence()) {
            val line = raw.trim()
            val head = yrcLineTag.find(line) ?: continue
            val lineStartMs = head.groupValues[1].toLongOrNull() ?: continue
            val lineDurationMs = head.groupValues[2].toLongOrNull() ?: 0L
            val words = mutableListOf<LyricWord>()
            for (match in yrcWordTag.findAll(line)) {
                val piece = match.groupValues[3]
                if (piece.all { it.isWhitespace() }) {
                    // Blank token = gap between words; rides on the word
                    // before it so joined text stays exact (iOS rule).
                    val last = words.lastOrNull() ?: continue
                    words[words.lastIndex] = last.copy(text = last.text + piece)
                    continue
                }
                val startMs = match.groupValues[1].toLongOrNull() ?: continue
                val durationMs = match.groupValues[2].toLongOrNull() ?: 0L
                words += LyricWord(text = piece, startMs = startMs, durationMs = durationMs)
            }
            if (words.isNotEmpty()) {
                words[0] = words[0].copy(text = words[0].text.trimStart())
                words[words.lastIndex] =
                    words[words.lastIndex].copy(text = words[words.lastIndex].text.trimEnd())
                words.removeAll { it.text.isEmpty() }
            }
            val text = words.joinToString("") { it.text }
            if (text.isEmpty()) continue
            val endMs = if (lineDurationMs > 0) {
                lineStartMs + lineDurationMs
            } else {
                words.lastOrNull()?.endMs ?: lineStartMs
            }
            lines += LyricLine(
                timeMs = lineStartMs,
                text = text,
                words = words,
                endMs = endMs,
            )
        }
        return lines.sortedBy { it.timeMs }
    }

    /**
     * NetEase `/song/lyric/v1` response → lines. Prefers yrc (real word
     * timing); falls back to lrc lines. Translation (`ytlrc`, else
     * `tlyric`) merges by nearest timestamp within 1.5 s — yrc lines can
     * start a few hundred ms off the lrc grid a translation follows (iOS).
     * Returns empty when the body carries no usable lyric.
     */
    fun parseNeteaseLyricResponse(root: JSONObject): List<LyricLine> {
        fun body(key: String): String =
            root.optJSONObject(key)?.optString("lyric").orEmpty()
        val yrcLines = parseYrc(body("yrc"))
        var lines = yrcLines.ifEmpty { parseLrcLines(body("lrc")) }
        if (lines.isEmpty()) return emptyList()
        val translation = parseLrcLines(body("ytlrc"))
            .ifEmpty { parseLrcLines(body("tlyric")) }
            .filter { it.text.isNotBlank() }
        if (translation.isNotEmpty()) {
            lines = lines.map { line ->
                val match = translation.minByOrNull { kotlin.math.abs(it.timeMs - line.timeMs) }
                    ?.takeIf { kotlin.math.abs(it.timeMs - line.timeMs) <= 1_500L }
                if (match == null || match.text == line.text) {
                    line
                } else {
                    line.copy(translation = match.text)
                }
            }
        }
        return lines
    }

    /** Plain LRC → lines (multiple timestamps per line, `.`/`:` fractions). */
    fun parseLrcLines(lrc: String): List<LyricLine> {
        val stamp = Regex("""\[(\d+):(\d+)(?:[.:](\d+))?]""")
        val out = mutableListOf<LyricLine>()
        for (raw in lrc.lineSequence()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            val matches = stamp.findAll(line).toList()
            if (matches.isEmpty()) continue
            val content = line.substring(matches.last().range.last + 1).trim()
            for (match in matches) {
                val timeMs = stampToMs(match) ?: continue
                out += LyricLine(timeMs = timeMs, text = content)
            }
        }
        return out.sortedBy { it.timeMs }
    }

    /**
     * Attaches measured words from a yrc-shaped [verbatim] string onto
     * existing [lines] (Soda / plugin verbatim), matched by nearest line
     * start within 1.5 s. Lines that already carry words are left alone.
     */
    fun attachVerbatim(lines: List<LyricLine>, verbatim: String?): List<LyricLine> {
        if (verbatim.isNullOrBlank() || lines.isEmpty()) return lines
        val timed = parseYrc(verbatim)
        if (timed.isEmpty()) return lines
        return lines.map { line ->
            if (line.words.isNotEmpty()) return@map line
            val match = timed.minByOrNull { kotlin.math.abs(it.timeMs - line.timeMs) }
                ?.takeIf { kotlin.math.abs(it.timeMs - line.timeMs) <= 1_500L }
                ?: return@map line
            // Only attach when the words actually spell this line; a
            // mismatched verbatim would highlight the wrong characters.
            if (match.text != line.text) {
                line
            } else {
                line.copy(words = match.words, endMs = line.endMs ?: match.endMs)
            }
        }
    }

    private val inlineStampTag = Regex("""<(\d+):(\d+)(?:[.:](\d+))?>""")

    /**
     * Recovers per-word timing from one LRC line body that carries inline
     * tags: enhanced-LRC `<mm:ss.xx>字` or yrc-shaped `(startMs,durMs,0)字`.
     * Returns null when the body has no usable word tags (the common QQ
     * case), so callers keep plain line timing.
     */
    fun parseInlineWordTags(body: String, lineStartMs: Long): List<LyricWord>? {
        val yrcMatches = yrcWordTag.findAll(body).toList()
        if (yrcMatches.isNotEmpty()) {
            val words = yrcMatches.mapNotNull { match ->
                val text = match.groupValues[3]
                if (text.isEmpty()) return@mapNotNull null
                LyricWord(
                    text = text,
                    startMs = match.groupValues[1].toLongOrNull() ?: return@mapNotNull null,
                    durationMs = match.groupValues[2].toLongOrNull() ?: 0L,
                )
            }
            return words.takeIf { it.isNotEmpty() }
        }
        val stampMatches = inlineStampTag.findAll(body).toList()
        if (stampMatches.isEmpty()) return null
        val words = mutableListOf<LyricWord>()
        // Text before the first tag starts with the line.
        val headText = body.substring(0, stampMatches.first().range.first)
        if (headText.isNotEmpty()) {
            words += LyricWord(text = headText, startMs = lineStartMs, durationMs = 0L)
        }
        for ((index, match) in stampMatches.withIndex()) {
            val textStart = match.range.last + 1
            val textEnd = if (index + 1 < stampMatches.size) {
                stampMatches[index + 1].range.first
            } else {
                body.length
            }
            val text = if (textEnd > textStart) body.substring(textStart, textEnd) else ""
            if (text.isEmpty()) continue
            val startMs = stampToMs(match) ?: continue
            words += LyricWord(text = text, startMs = startMs, durationMs = 0L)
        }
        if (words.isEmpty()) return null
        // Durations run to the next word; the last word's stays 0 and the
        // UI treats it as sung from its start.
        if (words.isNotEmpty()) {
            words[0] = words[0].copy(text = words[0].text.trimStart())
            words[words.lastIndex] =
                words[words.lastIndex].copy(text = words[words.lastIndex].text.trimEnd())
            words.removeAll { it.text.isEmpty() }
        }
        if (words.isEmpty()) return null
        return words.mapIndexed { index, word ->
            val next = words.getOrNull(index + 1)
            if (next != null && word.durationMs <= 0L) {
                word.copy(durationMs = (next.startMs - word.startMs).coerceAtLeast(0L))
            } else {
                word
            }
        }
    }

    /** Strips inline word tags, leaving the sung text. */
    fun stripInlineWordTags(body: String): String = body
        .replace(inlineStampTag, "")
        .replace(Regex("""\(\d+,\d+,\d+\)"""), "")

    private fun stampToMs(match: MatchResult): Long? {
        val minutes = match.groupValues[1].toLongOrNull() ?: return null
        val seconds = match.groupValues[2].toLongOrNull() ?: return null
        val fraction = match.groupValues[3]
        val fractionMs = when (fraction.length) {
            0 -> 0L
            1 -> (fraction.toLongOrNull() ?: return null) * 100
            2 -> (fraction.toLongOrNull() ?: return null) * 10
            else -> fraction.take(3).toLongOrNull() ?: return null
        }
        return (minutes * 60 + seconds) * 1000 + fractionMs
    }
}
