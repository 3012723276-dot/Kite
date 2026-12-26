package dev.yuxinqiao.kumone.data

/**
 * Japanese lyric readings for 设置 → 日文歌词读音, mirroring iOS
 * RomajiTranscriber / Furigana shapes without the OS tokenizer:
 *
 * - ROMAJI: a romaji line above the lyric, generated from the kana in
 *   the line (Hepburn). Kanji have no reading source on Android (no
 *   bundled dictionary, no romalrc in the lyric payload), so kanji are
 *   kept as-is in the romaji line instead of being guessed.
 * - FURIGANA: iOS puts kana over each kanji using the system
 *   morphological analyser. Android has no equivalent offline, so the
 *   kana already present in the line are shown as a reading line above
 *   it; kanji readings are not invented. This is an approximation —
 *   see the stage report.
 * - Lines without kana (Chinese / Latin lyrics) get no annotation,
 *   matching iOS isJapanese gating at line granularity.
 */
object LyricsReading {

    fun containsKana(text: String): Boolean = text.any { isKana(it) }

    private fun isKana(c: Char): Boolean =
        c in '\u3040'..'\u309f' || c in '\u30a0'..'\u30ff' ||
            c in '\uff66'..'\uff9d'

    /** Kana-only reading line for 汉字读音 mode, or null when the line
     *  carries no kana to show. */
    fun kanaLine(text: String): String? {
        if (!containsKana(text)) return null
        val kana = buildString {
            for (c in text) {
                when {
                    isKana(c) -> append(c)
                    c == ' ' || c == '\u3000' -> append(' ')
                    // Kanji / punctuation: no reading available, omitted
                    // rather than guessed.
                }
            }
        }.replace(Regex("\\s+"), " ").trim()
        return kana.takeIf { it.isNotBlank() }
    }

    /** Hepburn romaji for the kana in [text]; kanji and Latin pass
     *  through unchanged. Null when there is no kana to transcribe. */
    fun romajiLine(text: String): String? {
        if (!containsKana(text)) return null
        val normalized = normalizeKana(text)
        val out = StringBuilder()
        var i = 0
        var geminate = false
        while (i < normalized.length) {
            val c = normalized[i]
            // Long-vowel mark: repeat the previous vowel (Hepburn macron
            // is dropped, matching plain romalrc spelling).
            if (c == 'ー') {
                val lastVowel = out.lastOrNull { it in "aiueo" }
                if (lastVowel != null) out.append(lastVowel)
                i++
                continue
            }
            // Sokuon: double the next consonant (っち -> tchi handled by
            // the digraph table producing "tchi" via the c->t rule).
            if (c == 'っ') {
                geminate = true
                i++
                continue
            }
            val two = if (i + 1 < normalized.length) {
                normalized.substring(i, i + 2)
            } else {
                ""
            }
            val digraph = DIGRAPHS[two]
            val single = SINGLES[c]
            val romaji = digraph ?: single
            if (romaji != null) {
                if (geminate && romaji.isNotEmpty() && romaji[0] !in "aiueo") {
                    out.append(
                        if (romaji.startsWith("ch")) 't' else romaji[0],
                    )
                }
                geminate = false
                out.append(romaji)
                i += if (digraph != null) 2 else 1
                continue
            }
            geminate = false
            when {
                c == ' ' || c == '\u3000' -> out.append(' ')
                c in "、。！？!?・…「」『』（）()" -> Unit
                else -> out.append(c)
            }
            i++
        }
        val result = out.toString().replace(Regex("\\s+"), " ").trim()
        return result.takeIf { it.isNotBlank() && it != text.trim() }
    }

    /** Katakana -> hiragana so one table covers both; halfwidth kana
     *  are widened first. */
    private fun normalizeKana(text: String): String = buildString {
        for (c in text) {
            append(
                when {
                    c in '\u30a1'..'\u30f6' -> (c.code - 0x60).toChar()
                    c in '\uff66'..'\uff9d' -> HALFWIDTH[c] ?: c
                    else -> c
                },
            )
        }
    }

    private val HALFWIDTH: Map<Char, Char> = mapOf(
        'ｧ' to 'ぁ', 'ｨ' to 'ぃ', 'ｩ' to 'ぅ', 'ｪ' to 'ぇ', 'ｫ' to 'ぉ',
        'ｬ' to 'ゃ', 'ｭ' to 'ゅ', 'ｮ' to 'ょ', 'ｯ' to 'っ', 'ｰ' to 'ー',
        'ｱ' to 'あ', 'ｲ' to 'い', 'ｳ' to 'う', 'ｴ' to 'え', 'ｵ' to 'お',
        'ｶ' to 'か', 'ｷ' to 'き', 'ｸ' to 'く', 'ｹ' to 'け', 'ｺ' to 'こ',
        'ｻ' to 'さ', 'ｼ' to 'し', 'ｽ' to 'す', 'ｾ' to 'せ', 'ｿ' to 'そ',
        'ﾀ' to 'た', 'ﾁ' to 'ち', 'ﾂ' to 'つ', 'ﾃ' to 'て', 'ﾄ' to 'と',
        'ﾅ' to 'な', 'ﾆ' to 'に', 'ﾇ' to 'ぬ', 'ﾈ' to 'ね', 'ﾉ' to 'の',
        'ﾊ' to 'は', 'ﾋ' to 'ひ', 'ﾌ' to 'ふ', 'ﾍ' to 'へ', 'ﾎ' to 'ほ',
        'ﾏ' to 'ま', 'ﾐ' to 'み', 'ﾑ' to 'む', 'ﾒ' to 'め', 'ﾓ' to 'も',
        'ﾔ' to 'や', 'ﾕ' to 'ゆ', 'ﾖ' to 'よ',
        'ﾗ' to 'ら', 'ﾘ' to 'り', 'ﾙ' to 'る', 'ﾚ' to 'れ', 'ﾛ' to 'ろ',
        'ﾜ' to 'わ', 'ﾝ' to 'ん',
    )

    private val SINGLES: Map<Char, String> = mapOf(
        'あ' to "a", 'い' to "i", 'う' to "u", 'え' to "e", 'お' to "o",
        'か' to "ka", 'き' to "ki", 'く' to "ku", 'け' to "ke", 'こ' to "ko",
        'さ' to "sa", 'し' to "shi", 'す' to "su", 'せ' to "se", 'そ' to "so",
        'た' to "ta", 'ち' to "chi", 'つ' to "tsu", 'て' to "te", 'と' to "to",
        'な' to "na", 'に' to "ni", 'ぬ' to "nu", 'ね' to "ne", 'の' to "no",
        'は' to "ha", 'ひ' to "hi", 'ふ' to "fu", 'へ' to "he", 'ほ' to "ho",
        'ま' to "ma", 'み' to "mi", 'む' to "mu", 'め' to "me", 'も' to "mo",
        'や' to "ya", 'ゆ' to "yu", 'よ' to "yo",
        'ら' to "ra", 'り' to "ri", 'る' to "ru", 'れ' to "re", 'ろ' to "ro",
        'わ' to "wa", 'を' to "wo", 'ん' to "n",
        'が' to "ga", 'ぎ' to "gi", 'ぐ' to "gu", 'げ' to "ge", 'ご' to "go",
        'ざ' to "za", 'じ' to "ji", 'ず' to "zu", 'ぜ' to "ze", 'ぞ' to "zo",
        'だ' to "da", 'ぢ' to "ji", 'づ' to "zu", 'で' to "de", 'ど' to "do",
        'ば' to "ba", 'び' to "bi", 'ぶ' to "bu", 'べ' to "be", 'ぼ' to "bo",
        'ぱ' to "pa", 'ぴ' to "pi", 'ぷ' to "pu", 'ぺ' to "pe", 'ぽ' to "po",
        'ぁ' to "a", 'ぃ' to "i", 'ぅ' to "u", 'ぇ' to "e", 'ぉ' to "o",
        'ゃ' to "ya", 'ゅ' to "yu", 'ょ' to "yo", 'ゎ' to "wa",
        'ゐ' to "i", 'ゑ' to "e", 'ゔ' to "vu",
    )

    private val DIGRAPHS: Map<String, String> = mapOf(
        "きゃ" to "kya", "きゅ" to "kyu", "きょ" to "kyo",
        "しゃ" to "sha", "しゅ" to "shu", "しょ" to "sho",
        "ちゃ" to "cha", "ちゅ" to "chu", "ちょ" to "cho",
        "にゃ" to "nya", "にゅ" to "nyu", "にょ" to "nyo",
        "ひゃ" to "hya", "ひゅ" to "hyu", "ひょ" to "hyo",
        "みゃ" to "mya", "みゅ" to "myu", "みょ" to "myo",
        "りゃ" to "rya", "りゅ" to "ryu", "りょ" to "ryo",
        "ぎゃ" to "gya", "ぎゅ" to "gyu", "ぎょ" to "gyo",
        "じゃ" to "ja", "じゅ" to "ju", "じょ" to "jo",
        "ぢゃ" to "ja", "ぢゅ" to "ju", "ぢょ" to "jo",
        "びゃ" to "bya", "びゅ" to "byu", "びょ" to "byo",
        "ぴゃ" to "pya", "ぴゅ" to "pyu", "ぴょ" to "pyo",
        "ふぁ" to "fa", "ふぃ" to "fi", "ふぇ" to "fe", "ふぉ" to "fo",
        "うぃ" to "wi", "うぇ" to "we", "うぉ" to "wo",
        "ゔぁ" to "va", "ゔぃ" to "vi", "ゔぇ" to "ve", "ゔぉ" to "vo",
        "てぃ" to "ti", "でぃ" to "di", "とぅ" to "tu", "どぅ" to "du",
        "しぇ" to "she", "ちぇ" to "che", "じぇ" to "je",
        "つぁ" to "tsa", "つぃ" to "tsi", "つぇ" to "tse", "つぉ" to "tso",
    )
}
