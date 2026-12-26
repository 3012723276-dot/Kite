package dev.yuxinqiao.kumone.data.soda

import dev.yuxinqiao.kumone.data.LyricLine
import dev.yuxinqiao.kumone.data.LyricWord
import org.json.JSONArray
import org.json.JSONObject

/**
 * Original-platform Soda lyrics. The PC track detail carries the lyric
 * inline (`lyric.content`, plus `lyric.lang_translations`); content is
 * Soda's word-timed format `[startMs,durMs]<offMs,durMs,0>字…` (or plain
 * LRC on some tracks). Converted to LyricLine rows for the shared model,
 * with the yrc-shaped verbatim kept alongside for karaoke wipe. No
 * cross-platform fallback ever (iOS Beta36 rule).
 */
object SodaLyrics {

    data class Result(
        val lines: List<LyricLine>,
        /** yrc-shaped per-word timing, when the source carried word tags. */
        val verbatim: String? = null,
    )

    /** Pure parser for a track-detail payload; null when no lyric inside. */
    fun parse(data: ByteArray): Result? {
        val root = SodaParsers.parseRoot(data) ?: return null
        val lyric = findLyricObject(root, 0) ?: return null
        val content = lyric.optString("content")
        if (content.isBlank()) return null
        val converted = convertContent(content)
        if (converted.first.isEmpty()) return null

        var translationLines: List<LyricLine> = emptyList()
        val translations = lyric.optJSONObject("lang_translations")
        if (translations != null) {
            val entries = mutableListOf<Pair<String, String>>()
            val keys = translations.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                when (val value = translations.opt(key)) {
                    is String -> if (value.isNotEmpty()) entries += key to value
                    is JSONObject -> {
                        val text = value.optString("content")
                        if (text.isNotEmpty()) {
                            entries += (value.optString("lang").ifEmpty { key }) to text
                        }
                    }
                }
            }
            // Prefer a Chinese translation; a lone entry is used as-is,
            // several non-Chinese ones are left alone rather than guessed.
            val chinese = entries.firstOrNull { (key, _) ->
                val lower = key.lowercase()
                lower.contains("zh") || lower.contains("cn") || lower.contains("chinese")
            }
            val chosen = chinese ?: entries.singleOrNull()
            if (chosen != null) {
                translationLines = convertContent(chosen.second).first
            }
        }

        val lines = if (translationLines.isEmpty()) {
            converted.first
        } else {
            val byTime = translationLines.associateBy { it.timeMs }
            converted.first.map { line ->
                val translation = byTime[line.timeMs]?.text
                    ?: translationLines.minByOrNull { kotlin.math.abs(it.timeMs - line.timeMs) }
                        ?.takeIf { kotlin.math.abs(it.timeMs - line.timeMs) <= 500 }?.text
                if (translation.isNullOrEmpty()) line else line.copy(translation = translation)
            }
        }
        return Result(lines = lines, verbatim = converted.second)
    }

    private fun findLyricObject(node: Any?, depth: Int): JSONObject? {
        if (depth > 16) return null
        when (node) {
            is JSONObject -> {
                node.optJSONObject("lyric")?.let { lyric ->
                    if (lyric.optString("content").isNotEmpty()) return lyric
                }
                val lyricText = node.opt("lyric") as? String
                if (!lyricText.isNullOrEmpty()) {
                    return JSONObject().put("content", lyricText)
                }
                if (node.optString("content").isNotEmpty() &&
                    (node.has("lang_translations") || node.has("lang"))
                ) {
                    return node
                }
                val preferred = listOf("track", "data", "result", "entity")
                val keys = preferred.filter { node.has(it) } +
                    node.keys().asSequence().filter { it !in preferred }.sorted().toList()
                for (key in keys) {
                    findLyricObject(node.opt(key), depth + 1)?.let { return it }
                }
            }
            is JSONArray -> for (i in 0 until node.length()) {
                findLyricObject(node.opt(i), depth + 1)?.let { return it }
            }
        }
        return null
    }

    private val lineTag = Regex("""^\[(\d+),(\d+)](.*)$""")
    private val lrcTag = Regex("""^\[(\d+):(\d+)(?:[.:](\d+))?]""")
    private val wordTag = Regex("""<(\d+)(?:,(\d+))?(?:,\d+)?>|\((\d+),(\d+),\d+\)""")

    private data class WordSegment(
        var text: String,
        val startMs: Long,
        var durationMs: Long,
        val timed: Boolean,
    )

    /**
     * Soda lyric content -> (lines, verbatim yrc or null). Line heads are
     * `[startMs,durMs]`; word tags are `<offsetMs,durMs,0>字` (offset
     * from line start), `<offsetMs>字`, or yrc-shaped `(startMs,durMs,0)字`.
     * Plain LRC lines pass through with word tags stripped.
     * Untimed/metadata lines are dropped.
     */
    fun convertContent(content: String): Pair<List<LyricLine>, String?> {
        val lines = mutableListOf<LyricLine>()
        val verbatimLines = mutableListOf<String>()
        for (raw in content.lines()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            val lrc = lrcTag.find(line)
            if (lrc != null) {
                val minutes = lrc.groupValues[1].toLongOrNull() ?: continue
                val seconds = lrc.groupValues[2].toLongOrNull() ?: continue
                val fraction = lrc.groupValues[3]
                val fractionMs = when (fraction.length) {
                    0 -> 0L
                    1 -> (fraction.toLongOrNull() ?: 0L) * 100
                    2 -> (fraction.toLongOrNull() ?: 0L) * 10
                    else -> fraction.take(3).toLongOrNull() ?: 0L
                }
                val text = stripWordTags(line.substring(lrc.range.last + 1)).trim()
                if (text.isNotEmpty()) {
                    lines += LyricLine(
                        timeMs = minutes * 60_000 + seconds * 1000 + fractionMs,
                        text = text,
                    )
                }
                continue
            }
            val head = lineTag.find(line) ?: continue
            val startMs = head.groupValues[1].toLongOrNull() ?: continue
            val durationMs = head.groupValues[2].toLongOrNull() ?: continue
            val body = head.groupValues[3]
            val words = lyricWords(body, startMs, durationMs)
            val text = words.joinToString("") { it.text }.trim()
            if (text.isEmpty()) continue
            // Attach the measured per-word timing to the line itself so
            // the player highlights by real timestamps; the yrc-shaped
            // verbatim string below stays for compatibility. Trimming
            // mirrors the line text so joined words == text.
            val timedWords = if (words.any { it.timed }) {
                val mapped = words.map {
                    LyricWord(
                        text = it.text,
                        startMs = it.startMs,
                        durationMs = maxOf(it.durationMs, 0L),
                    )
                }.toMutableList()
                if (mapped.isNotEmpty()) {
                    mapped[0] = mapped[0].copy(text = mapped[0].text.trimStart())
                    mapped[mapped.lastIndex] =
                        mapped[mapped.lastIndex].copy(text = mapped[mapped.lastIndex].text.trimEnd())
                    mapped.removeAll { it.text.isEmpty() }
                }
                mapped
            } else {
                emptyList()
            }
            lines += LyricLine(
                timeMs = startMs,
                text = text,
                words = timedWords,
                endMs = if (durationMs > 0) startMs + durationMs else null,
            )
            if (words.any { it.timed }) {
                val verbatimWords = words.joinToString("") { word ->
                    "(${word.startMs},${maxOf(word.durationMs, 1L)},0)${word.text}"
                }
                verbatimLines += "[$startMs,$durationMs]$verbatimWords"
            }
        }
        return lines.sortedBy { it.timeMs } to
            verbatimLines.ifEmpty { null }?.joinToString("\n")
    }

    private fun lyricWords(body: String, lineStartMs: Long, lineDurationMs: Long): List<WordSegment> {
        val lineEndMs = lineStartMs + maxOf(lineDurationMs, 0L)
        val matches = wordTag.findAll(body).toList()
        if (matches.isEmpty()) {
            return listOf(WordSegment(body, lineStartMs, lineDurationMs, timed = false))
        }
        val segments = mutableListOf<WordSegment>()
        fun appendSegment(text: String, startMs: Long, durationMs: Long?, timed: Boolean) {
            if (text.all { it.isWhitespace() }) {
                segments.lastOrNull()?.let { it.text += text }
                return
            }
            segments += WordSegment(text, startMs, durationMs ?: 0L, timed)
        }
        val first = matches.first()
        if (first.range.first > 0) {
            appendSegment(body.substring(0, first.range.first), lineStartMs, null, timed = false)
        }
        for ((index, match) in matches.withIndex()) {
            val textStart = match.range.last + 1
            val textEnd = if (index + 1 < matches.size) matches[index + 1].range.first else body.length
            val text = if (textEnd > textStart) body.substring(textStart, textEnd) else ""
            val absolute = match.groupValues[3].toLongOrNull()
            val startMs: Long
            var durationMs: Long?
            if (absolute != null) {
                // (startMs,durMs,0) — already absolute.
                startMs = absolute
                durationMs = match.groupValues[4].toLongOrNull()
            } else {
                val offset = match.groupValues[1].toLongOrNull() ?: continue
                // <offsetMs[,durMs]> — offset from line start; an offset
                // that only makes sense as absolute time is read as one.
                startMs = when {
                    offset <= lineDurationMs + 5000 -> lineStartMs + offset
                    offset in lineStartMs..(lineEndMs + 5000) -> offset
                    else -> lineStartMs + offset
                }
                durationMs = match.groupValues[2].toLongOrNull()
            }
            appendSegment(text, startMs, durationMs, timed = true)
        }
        for (index in segments.indices) {
            if (segments[index].durationMs <= 0) {
                val next = if (index + 1 < segments.size) segments[index + 1].startMs else lineEndMs
                segments[index].durationMs = maxOf(next - segments[index].startMs, 1L)
            }
        }
        segments.firstOrNull()?.let { it.text = it.text.trimStart() }
        segments.lastOrNull()?.let { it.text = it.text.trimEnd() }
        return segments.filter { it.text.isNotEmpty() }
    }

    private fun stripWordTags(line: String): String =
        line.replace(Regex("""<\d+(?:,\d+){0,2}>|\(\d+,\d+,\d+\)"""), "")
}
