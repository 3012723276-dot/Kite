package dev.yuxinqiao.kumone.data.soda

import java.io.File
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

/**
 * Soda PC full-track streams are CENC-encrypted MP4 (`enca` sample entry
 * + `senc` IVs), not plain m4a. The PlayInfo entry carries PlayAuth
 * (spade_a); decoding it yields the AES key and each sample is
 * AES-128-CTR under its senc IV (counter = IV in the high bytes, low
 * bytes zero, big-endian increment).
 *
 * Ported shape-for-shape from iOS SodaAudioDecryptor.swift (which notes
 * the public protocol write-ups it was checked against; reimplemented,
 * no code copied). Pure Kotlin + javax.crypto; MP4 box parsing is
 * hand-written and defensive — malformed input throws, never crashes.
 */
object SodaAudioDecryptor {

    class DecryptException(message: String) : SodaException(message)

    // ---- PlayAuth (spade_a) -> AES key ----

    /**
     * spade_a layout: base64 of [marker][scrambled tail][tag].
     * tagLen = (b0^b1^b2) - '0'; the tail is bytes[1 .. len-tagLen] and
     * the tag is the last tagLen bytes xored with the two bytes before
     * it. The PC player-info PlayAuth is the V1 family with tag "11" and
     * plaintext [versionLen hex digit][32 hex key][version], e.g.
     * "1" + key + "1". V2 (tag app_v2/web_v2) swaps adjacent byte pairs
     * first and also subtracts the rolling previous byte. The
     * desktop-cache variant ([base36 length][hex key]) is a fallback.
     * Unscramble byte i as (tail[i] ^ prev2[i] - delta) with virtual
     * prev2 seeds and delta = 21 + popcount(i); native wrapping is
     * mod 256, mod 255 is tried next. Extraction is strict, so a wrong
     * variant cannot slip through.
     */
    fun keyFromPlayAuth(playAuth: String): ByteArray? {
        val parsed = parsePlayAuth(playAuth) ?: return null
        val tail = parsed.first
        val head = parsed.second
        val swapped = tail.copyOf()
        var i = 0
        while (i + 1 < swapped.size) {
            val tmp = swapped[i]
            swapped[i] = swapped[i + 1]
            swapped[i + 1] = tmp
            i += 2
        }
        val isV2 = head.startsWith("app_v2") || head.startsWith("web_v2")
        // (bytes, v2, sign, modulus), native shape first.
        val native: List<Array<Any>> = if (isV2) {
            listOf(
                arrayOf(swapped, true, -1, 256),
                arrayOf(swapped, true, -1, 255),
                arrayOf(tail, false, -1, 256),
                arrayOf(tail, false, -1, 255),
            )
        } else {
            listOf(
                arrayOf(tail, false, -1, 256),
                arrayOf(tail, false, -1, 255),
                arrayOf(swapped, true, -1, 256),
                arrayOf(swapped, true, -1, 255),
            )
        }
        val flipped: List<Array<Any>> = if (isV2) {
            listOf(arrayOf(swapped, true, 1, 256), arrayOf(tail, false, 1, 256))
        } else {
            listOf(arrayOf(tail, false, 1, 256), arrayOf(swapped, true, 1, 256))
        }
        for (variant in native + flipped) {
            @Suppress("UNCHECKED_CAST")
            val bytes = variant[0] as ByteArray
            val plain = unscramble(
                bytes,
                v2 = variant[1] as Boolean,
                sign = variant[2] as Int,
                modulus = variant[3] as Int,
            )
            extractKey(plain)?.let { return it }
        }
        return null
    }

    /** Decoded spade tag ("11" / "app_v2" / "web_v2" / ""), for diagnostics. */
    fun playAuthHead(playAuth: String): String = parsePlayAuth(playAuth)?.second ?: "?"

    private fun parsePlayAuth(playAuth: String): Pair<ByteArray, String>? {
        var text = playAuth.trim().replace('-', '+').replace('_', '/')
        while (text.length % 4 != 0) text += "="
        val raw = try {
            Base64.getDecoder().decode(text)
        } catch (_: Exception) {
            return null
        }
        if (raw.size <= 8) return null
        val headLength = ((raw[0].toInt() and 0xff) xor
            (raw[1].toInt() and 0xff) xor (raw[2].toInt() and 0xff)) - 48
        if (headLength < 0 || raw.size - headLength - 1 <= 8) return null
        val tail = raw.copyOfRange(1, raw.size - headLength)
        var head = ""
        if (headLength > 0) {
            val at = raw.size - headLength
            if (at < 2) return null
            val mask = (raw[at - 2].toInt() xor raw[at - 1].toInt()) and 0xff
            val decoded = ByteArray(headLength) { index ->
                ((raw[at + index].toInt() and 0xff) xor mask).toByte()
            }
            head = String(decoded, Charsets.US_ASCII)
        }
        return tail to head
    }

    private fun unscramble(tail: ByteArray, v2: Boolean, sign: Int, modulus: Int): ByteArray {
        val plain = ByteArray(tail.size)
        for (index in tail.indices) {
            val prev2 = when (index) {
                0 -> 0xfa
                1 -> 0x55
                else -> tail[index - 2].toInt() and 0xff
            }
            var value = ((tail[index].toInt() and 0xff) xor prev2) +
                sign * (21 + Integer.bitCount(index))
            if (v2) {
                // Rolling previous byte: 0x55 for the first pair, then
                // tail[1], tail[1], tail[3], ...
                val rolling = if (index < 2) 0x55
                else tail[index - 1 - (index % 2)].toInt() and 0xff
                value -= rolling
            }
            plain[index] = (((value % modulus) + modulus) % modulus).toByte()
        }
        return plain
    }

    private fun extractKey(plain: ByteArray): ByteArray? {
        if (plain.isEmpty()) return null
        val first = plain[0].toInt() and 0xff
        // PC / TT layout: [versionLen][hex key][version], e.g. "1"+32hex+"1".
        hexValue(first)?.let { versionLength ->
            if (versionLength >= 1 && plain.size > 1 + versionLength) {
                val keyCount = plain.size - 1 - versionLength
                if (keyCount == 32 || keyCount == 64) {
                    val hex = plain.copyOfRange(1, 1 + keyCount)
                    val version = plain.copyOfRange(1 + keyCount, plain.size)
                    if (hex.all { hexValue(it.toInt() and 0xff) != null } &&
                        version.all { isVersionByte(it.toInt() and 0xff) }
                    ) {
                        hexToBytes(hex)?.takeIf { it.size == keyCount / 2 }?.let { return it }
                    }
                }
            }
        }
        // Desktop-cache layout: [base36 key length][hex key].
        base36Value(first)?.let { length ->
            if ((length == 32 || length == 64) && plain.size >= 1 + length) {
                val hex = plain.copyOfRange(1, 1 + length)
                if (hex.all { hexValue(it.toInt() and 0xff) != null }) {
                    hexToBytes(hex)?.takeIf { it.size == length / 2 }?.let { return it }
                }
            }
        }
        // Bare hex key with no framing.
        if ((plain.size == 32 || plain.size == 64) &&
            plain.all { hexValue(it.toInt() and 0xff) != null }
        ) {
            return hexToBytes(plain)
        }
        return null
    }

    private fun isVersionByte(byte: Int): Boolean =
        byte in 48..57 || byte in 65..90 || byte in 97..122 ||
            byte == 46 || byte == 95 || byte == 45

    private fun hexValue(byte: Int): Int? = when (byte) {
        in 48..57 -> byte - 48
        in 97..102 -> byte - 97 + 10
        in 65..70 -> byte - 65 + 10
        else -> null
    }

    private fun base36Value(byte: Int): Int? = when (byte) {
        in 48..57 -> byte - 48
        in 97..122 -> byte - 97 + 10
        in 65..90 -> byte - 65 + 10
        else -> null
    }

    private fun hexToBytes(hex: ByteArray): ByteArray? {
        if (hex.size % 2 != 0) return null
        val out = ByteArray(hex.size / 2)
        for (i in out.indices) {
            val hi = hexValue(hex[i * 2].toInt() and 0xff) ?: return null
            val lo = hexValue(hex[i * 2 + 1].toInt() and 0xff) ?: return null
            out[i] = ((hi shl 4) or lo).toByte()
        }
        return out
    }

    // ---- CENC MP4 decryption ----

    fun decrypt(data: ByteArray, playAuth: String): ByteArray {
        val key = keyFromPlayAuth(playAuth)
            ?: throw DecryptException("PlayAuth 解不出密钥")
        return decrypt(data, key)
    }

    /**
     * Decrypts a whole CENC MP4 in memory and returns a plain MP4 (enca
     * patched back to mp4a/fLaC, sinf/senc/pssh neutralised to `free` so
     * offsets never shift). Plain (unencrypted, no senc) input is
     * returned unchanged.
     */
    fun decrypt(data: ByteArray, key: ByteArray): ByteArray {
        val bytes = data.copyOf()
        val boxes = Box.parse(bytes, 0, bytes.size)
        if (boxes.none { it.type == "moov" } || boxes.none { it.type == "mdat" }) {
            throw DecryptException("音频不是 CENC 加密 MP4")
        }
        val stbl = findBox("stbl", boxes, bytes, 0)
            ?: throw DecryptException("加密 MP4 结构异常：无 stbl")
        val children = Box.parse(bytes, stbl.contentStart, stbl.end)
        fun child(type: String): Box? = children.firstOrNull { it.type == type }

        val stsz = child("stsz") ?: throw DecryptException("加密 MP4 结构异常：无 stsz")
        val sizes = sampleSizes(bytes, stsz)
        if (sizes.isEmpty()) throw DecryptException("加密 MP4 结构异常：stsz 为空")

        val chunkOffsets: List<Long> = when {
            child("stco") != null -> uint32List(bytes, child("stco")!!)
            child("co64") != null -> uint64List(bytes, child("co64")!!)
            else -> throw DecryptException("加密 MP4 结构异常：无 stco/co64")
        }
        val stsc = child("stsc") ?: throw DecryptException("加密 MP4 结构异常：无 stsc")
        val offsets = sampleOffsets(sizes, chunkOffsets, stscEntries(bytes, stsc))

        val senc = child("senc") ?: return data // not CENC-encrypted
        val ivSize = defaultIvSize(bytes, stbl) ?: 8
        val entries = sencEntries(bytes, senc, ivSize)
        if (entries.size < sizes.size) {
            throw DecryptException(
                "加密 MP4 结构异常：senc 条目 ${entries.size} < sample ${sizes.size}",
            )
        }
        for (index in sizes.indices) {
            val start = offsets[index]
            val size = sizes[index]
            if (start < 0 || size < 0 || start + size > bytes.size) {
                throw DecryptException("加密 MP4 结构异常：sample $index 越界")
            }
            val entry = entries[index]
            if (entry.subsamples.isEmpty()) {
                xorCtr(bytes, start, start + size, key, entry.iv, streamOffset = 0)
            } else {
                // Protected ranges form one CTR stream; clear ranges
                // pass through. Counter state carries via byte position.
                var position = 0
                var cursor = start
                for ((clear, protectedBytes) in entry.subsamples) {
                    cursor += clear
                    if (cursor < start || cursor + protectedBytes > start + size) {
                        throw DecryptException("加密 MP4 结构异常：subsample 越界")
                    }
                    xorCtr(bytes, cursor, cursor + protectedBytes, key, entry.iv, position)
                    position += protectedBytes
                    cursor += protectedBytes
                }
            }
        }
        patchBoxes(bytes, boxes, 0)
        return bytes
    }

    /**
     * AES-CTR XOR over a byte range. Counter block is the IV in the high
     * bytes (8-byte IV: low 8 zero; 16-byte IV: as-is), incremented as a
     * 128-bit big-endian integer per block. [streamOffset] resumes
     * mid-stream for subsample ranges. Keystream is generated in chunks
     * so a huge sample never needs a same-size counter buffer.
     */
    fun xorCtr(
        bytes: ByteArray,
        start: Int,
        end: Int,
        key: ByteArray,
        iv: ByteArray,
        streamOffset: Int = 0,
    ) {
        if (end <= start) return
        val counter = ByteArray(16)
        iv.copyInto(counter, 0, 0, minOf(iv.size, 16))
        val cipher = Cipher.getInstance("AES/ECB/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        var position = start
        var streamPos = streamOffset
        val chunkBlocks = 4096
        while (position < end) {
            val skip = streamPos % 16
            val remaining = end - position
            val blocks = minOf(chunkBlocks, (skip + remaining + 15) / 16)
            val counters = ByteArray(blocks * 16)
            val firstBlock = streamPos / 16
            for (block in 0 until blocks) {
                val value = counter.copyOf()
                addBigEndian(value, (firstBlock + block).toLong())
                value.copyInto(counters, block * 16)
            }
            val keystream = cipher.doFinal(counters)
            val take = minOf(remaining, blocks * 16 - skip)
            for (i in 0 until take) {
                bytes[position + i] =
                    (bytes[position + i].toInt() xor keystream[skip + i].toInt()).toByte()
            }
            position += take
            streamPos += take
        }
    }

    private fun addBigEndian(block: ByteArray, value: Long) {
        var carry = value
        var index = block.size - 1
        while (carry > 0 && index >= 0) {
            val sum = (block[index].toLong() and 0xff) + (carry and 0xff)
            block[index] = (sum and 0xff).toByte()
            carry = (carry ushr 8) + (sum ushr 8)
            index--
        }
    }

    // ---- materialize: download + decrypt + cache ----

    /**
     * Turns a CENC stream into a local plain .m4a file. The key is
     * validated BEFORE downloading the ciphertext (a bad PlayAuth must
     * not cost a full download on every fallback leg). Cached by
     * track + URL/PlayAuth digest; cache pruned to the newest 24 files.
     * Returns the file; callers hand the player its file:// URI.
     */
    fun materializeToFile(
        cacheDir: File,
        trackId: String,
        streamUrl: String,
        playAuth: String,
        download: (String) -> ByteArray,
    ): File {
        val key = keyFromPlayAuth(playAuth)
            ?: throw DecryptException(
                "汽水PlayAuth解不出密钥 head=${playAuthHead(playAuth)} 长度${playAuth.length}",
            )
        val digest = MessageDigest.getInstance("SHA-256")
            .digest((streamUrl + playAuth).toByteArray(Charsets.UTF_8))
        val stamp = digest.joinToString("") { "%02x".format(it) }.take(16)
        val directory = File(cacheDir, "PinelySodaDecrypted")
        if (!directory.exists()) directory.mkdirs()
        val safeTrackId = trackId.filter { it.isLetterOrDigit() || it == '-' || it == '_' }
            .ifEmpty { "track" }
        val file = File(directory, "$safeTrackId-$stamp.m4a")
        if (file.exists() && file.length() > 0) return file
        val encrypted = download(streamUrl)
        val plain = decrypt(encrypted, key)
        val tmp = File(directory, file.name + ".tmp")
        tmp.writeBytes(plain)
        if (!tmp.renameTo(file)) {
            tmp.copyTo(file, overwrite = true)
            tmp.delete()
        }
        pruneCache(directory)
        return file
    }

    private fun pruneCache(directory: File) {
        val files = directory.listFiles { f -> f.isFile && f.name.endsWith(".m4a") }
            ?: return
        if (files.size <= 24) return
        val sorted = files.sortedBy { it.lastModified() }
        for (file in sorted.take(files.size - 24)) {
            try {
                file.delete()
            } catch (_: Exception) {
                // Pruning is best-effort.
            }
        }
    }

    // ---- MP4 box parsing ----

    internal class Box(val type: String, val start: Int, val contentStart: Int, val end: Int) {
        companion object {
            fun parse(bytes: ByteArray, from: Int, to: Int): List<Box> {
                val boxes = mutableListOf<Box>()
                var cursor = from
                while (cursor + 8 <= to && cursor >= 0) {
                    var size = uint32(bytes, cursor)
                    val type = String(bytes, cursor + 4, 4, Charsets.US_ASCII)
                    var header = 8
                    when {
                        size == 1L -> {
                            if (cursor + 16 > to) break
                            size = uint64(bytes, cursor + 8)
                            header = 16
                        }
                        size == 0L -> size = (to - cursor).toLong()
                    }
                    if (size < header || size > Int.MAX_VALUE || cursor + size > to) break
                    boxes += Box(type, cursor, cursor + header, cursor + size.toInt())
                    cursor += size.toInt()
                }
                return boxes
            }
        }
    }

    private val containerTypes = setOf(
        "moov", "trak", "mdia", "minf", "stbl", "edts", "dinf", "udta", "sinf", "schi", "enca",
    )

    private fun findBox(type: String, boxes: List<Box>, bytes: ByteArray, depth: Int): Box? {
        if (depth > 12) return null
        for (box in boxes) {
            if (box.type == type) return box
            if (box.type in containerTypes || box.type == "stsd") {
                // stsd carries version/flags + entry_count before its
                // sample entries; enca entries carry audio fields first.
                val skip = if (box.type == "stsd") 8 else 0
                val from = box.contentStart + skip
                if (from < box.end) {
                    val children = Box.parse(bytes, from, box.end)
                    findBox(type, children, bytes, depth + 1)?.let { return it }
                }
                if (box.type == "enca" || type == "tenc") {
                    scanBox(type, box, bytes)?.let { return it }
                }
            }
        }
        return null
    }

    /** Finds a box by scanning for its type tag inside a parent. */
    private fun scanBox(type: String, parent: Box, bytes: ByteArray): Box? {
        val needle = type.toByteArray(Charsets.US_ASCII)
        if (needle.size != 4) return null
        var cursor = parent.contentStart
        while (cursor + 8 <= parent.end) {
            if (bytes[cursor + 4] == needle[0] && bytes[cursor + 5] == needle[1] &&
                bytes[cursor + 6] == needle[2] && bytes[cursor + 7] == needle[3]
            ) {
                val size = uint32(bytes, cursor)
                if (size >= 8 && cursor + size <= parent.end) {
                    return Box(type, cursor, cursor + 8, cursor + size.toInt())
                }
            }
            cursor++
        }
        return null
    }

    /** enca -> mp4a (or fLaC when dfLa rides inside), sinf/senc/pssh -> free. */
    private fun patchBoxes(bytes: ByteArray, boxes: List<Box>, depth: Int) {
        if (depth > 12) return
        for (box in boxes) {
            when (box.type) {
                "enca" -> {
                    val isFlac = containsType(bytes, box.contentStart, box.end, "dfLa")
                    writeType(bytes, box.start + 4, if (isFlac) "fLaC" else "mp4a")
                    scanBox("sinf", box, bytes)?.let { writeType(bytes, it.start + 4, "free") }
                }
                "moov", "trak", "mdia", "minf", "stbl", "edts", "dinf", "udta", "stsd" -> {
                    val skip = if (box.type == "stsd") 8 else 0
                    val from = box.contentStart + skip
                    if (from < box.end) {
                        patchBoxes(bytes, Box.parse(bytes, from, box.end), depth + 1)
                    }
                }
                "sinf", "senc", "pssh" -> writeType(bytes, box.start + 4, "free")
            }
        }
    }

    private fun containsType(bytes: ByteArray, from: Int, to: Int, type: String): Boolean {
        val needle = type.toByteArray(Charsets.US_ASCII)
        if (to - from < needle.size) return false
        outer@ for (i in from..to - needle.size) {
            for (j in needle.indices) {
                if (bytes[i + j] != needle[j]) continue@outer
            }
            return true
        }
        return false
    }

    private fun writeType(bytes: ByteArray, offset: Int, type: String) {
        val raw = type.toByteArray(Charsets.US_ASCII)
        raw.copyInto(bytes, offset, 0, minOf(raw.size, 4))
    }

    // ---- sample table readers ----

    private fun sampleSizes(bytes: ByteArray, box: Box): List<Int> {
        val base = box.contentStart
        if (base + 12 > box.end) throw DecryptException("加密 MP4 结构异常：stsz 太短")
        val uniform = uint32(bytes, base + 4)
        val count = uint32(bytes, base + 8)
        if (count > 10_000_000L) throw DecryptException("加密 MP4 结构异常：stsz 条目越界")
        if (uniform > 0) {
            if (uniform > Int.MAX_VALUE) throw DecryptException("加密 MP4 结构异常：stsz 越界")
            return List(count.toInt()) { uniform.toInt() }
        }
        if (base + 12 + count * 4 > box.end) {
            throw DecryptException("加密 MP4 结构异常：stsz 条目越界")
        }
        return List(count.toInt()) { index ->
            val size = uint32(bytes, base + 12 + index * 4)
            if (size > Int.MAX_VALUE) throw DecryptException("加密 MP4 结构异常：sample 越界")
            size.toInt()
        }
    }

    private fun uint32List(bytes: ByteArray, box: Box): List<Long> {
        val base = box.contentStart
        if (base + 8 > box.end) throw DecryptException("加密 MP4 结构异常：${box.type} 太短")
        val count = uint32(bytes, base + 4)
        if (base + 8 + count * 4 > box.end) {
            throw DecryptException("加密 MP4 结构异常：${box.type} 越界")
        }
        return List(count.toInt()) { uint32(bytes, base + 8 + it * 4) }
    }

    private fun uint64List(bytes: ByteArray, box: Box): List<Long> {
        val base = box.contentStart
        if (base + 8 > box.end) throw DecryptException("加密 MP4 结构异常：${box.type} 太短")
        val count = uint32(bytes, base + 4)
        if (base + 8 + count * 8 > box.end) {
            throw DecryptException("加密 MP4 结构异常：${box.type} 越界")
        }
        return List(count.toInt()) { uint64(bytes, base + 8 + it * 8) }
    }

    private fun stscEntries(bytes: ByteArray, box: Box): List<Pair<Long, Long>> {
        val base = box.contentStart
        if (base + 8 > box.end) throw DecryptException("加密 MP4 结构异常：stsc 太短")
        val count = uint32(bytes, base + 4)
        if (base + 8 + count * 12 > box.end) {
            throw DecryptException("加密 MP4 结构异常：stsc 越界")
        }
        return List(count.toInt()) { index ->
            val at = base + 8 + index * 12
            uint32(bytes, at) to uint32(bytes, at + 4)
        }
    }

    private fun sampleOffsets(
        sizes: List<Int>,
        chunkOffsets: List<Long>,
        stsc: List<Pair<Long, Long>>,
    ): List<Int> {
        if (chunkOffsets.isEmpty() || stsc.isEmpty()) {
            throw DecryptException("加密 MP4 结构异常：chunk 表为空")
        }
        val offsets = ArrayList<Int>(sizes.size)
        var sample = 0
        for (chunkIndex in chunkOffsets.indices) {
            val chunkNumber = (chunkIndex + 1).toLong()
            val perChunk = stsc.lastOrNull { it.first <= chunkNumber }?.second ?: 0L
            var cursor = chunkOffsets[chunkIndex]
            var inChunk = 0L
            while (inChunk < perChunk && sample < sizes.size) {
                if (cursor < 0 || cursor > Int.MAX_VALUE) {
                    throw DecryptException("加密 MP4 结构异常：sample 偏移越界")
                }
                offsets += cursor.toInt()
                cursor += sizes[sample]
                sample++
                inChunk++
            }
            if (sample >= sizes.size) break
        }
        if (offsets.size != sizes.size) {
            throw DecryptException(
                "加密 MP4 结构异常：sample 偏移 ${offsets.size}/${sizes.size}",
            )
        }
        return offsets
    }

    internal class SencEntry(
        val iv: ByteArray,
        val subsamples: List<Pair<Int, Int>> = emptyList(),
    )

    private fun sencEntries(bytes: ByteArray, box: Box, ivSize: Int): List<SencEntry> {
        val base = box.contentStart
        if (base + 8 > box.end) throw DecryptException("加密 MP4 结构异常：senc 太短")
        val flags = uint32(bytes, base) and 0xffffffL
        val count = uint32(bytes, base + 4)
        if (count > 10_000_000L) throw DecryptException("加密 MP4 结构异常：senc 越界")
        var cursor = base + 8
        val entries = ArrayList<SencEntry>()
        repeat(count.toInt()) {
            if (cursor + ivSize > box.end) {
                throw DecryptException("加密 MP4 结构异常：senc IV 越界")
            }
            val iv = bytes.copyOfRange(cursor, cursor + ivSize)
            cursor += ivSize
            val subsamples = mutableListOf<Pair<Int, Int>>()
            if (flags and 1L != 0L) {
                if (cursor + 2 > box.end) {
                    throw DecryptException("加密 MP4 结构异常：senc subsample 越界")
                }
                val subCount = uint16(bytes, cursor)
                cursor += 2
                repeat(subCount) {
                    if (cursor + 6 > box.end) {
                        throw DecryptException("加密 MP4 结构异常：senc subsample 越界")
                    }
                    val clear = uint16(bytes, cursor)
                    val protectedBytes = uint32(bytes, cursor + 2)
                    if (protectedBytes > Int.MAX_VALUE) {
                        throw DecryptException("加密 MP4 结构异常：subsample 越界")
                    }
                    subsamples += clear to protectedBytes.toInt()
                    cursor += 6
                }
            }
            entries += SencEntry(iv, subsamples)
        }
        return entries
    }

    /**
     * tenc default_Per_Sample_IV_Size inside stsd>enca>sinf>schi.
     * Version 0: reserved(1)+isProtected(1)+IVSize(1); version 1 adds a
     * pattern byte before isProtected.
     */
    private fun defaultIvSize(bytes: ByteArray, stbl: Box): Int? {
        val tenc = findBox("tenc", listOf(stbl), bytes, 0) ?: return null
        val base = tenc.contentStart
        if (base + 8 > tenc.end) return null
        val version = bytes[base].toInt() and 0xff
        val at = base + 4 + if (version == 0) 2 else 3
        if (at >= tenc.end) return null
        val size = bytes[at].toInt() and 0xff
        return if (size == 8 || size == 16) size else null
    }

    // ---- big-endian readers (callers bounds-check) ----

    internal fun uint16(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and 0xff) shl 8) or (bytes[offset + 1].toInt() and 0xff)

    internal fun uint32(bytes: ByteArray, offset: Int): Long =
        ((bytes[offset].toLong() and 0xff) shl 24) or
            ((bytes[offset + 1].toLong() and 0xff) shl 16) or
            ((bytes[offset + 2].toLong() and 0xff) shl 8) or
            (bytes[offset + 3].toLong() and 0xff)

    internal fun uint64(bytes: ByteArray, offset: Int): Long =
        (uint32(bytes, offset) shl 32) or uint32(bytes, offset + 4)
}
