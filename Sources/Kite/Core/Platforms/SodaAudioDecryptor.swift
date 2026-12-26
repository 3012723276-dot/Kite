import CommonCrypto
import Foundation

/// Beta32: Soda PC full-track streams are CENC-encrypted MP4
/// (`enca` sample entry + `senc` IVs), not plain m4a. Beta31
/// resolved the full-track URL (device log: pc/track整曲
/// 221秒） and handed the ciphertext straight to AVPlayer,
/// which cannot play it — previews are plain, which is why
/// only previews ever sounded. The PlayInfo entry carries
/// `PlayAuth` (spade_a); decoding it yields the AES key and
/// each sample is AES-128-CTR under its senc IV (counter =
/// IV in the high 8 bytes, low 8 zero, big-endian increment).
/// Algorithm shape checked against public protocol write-ups
/// (520Qiuyu/qishui-decrypt-tool README, guohuiyuan/music-lib
/// Soda notes, 2026-12-26); reimplemented here, no code copied.
enum SodaAudioDecryptor {
    enum DecryptError: LocalizedError {
        case badPlayAuth
        case notEncryptedMP4
        case malformed(String)

        var errorDescription: String? {
            switch self {
            case .badPlayAuth:
                return "PlayAuth 解不出密钥"
            case .notEncryptedMP4:
                return "音频不是 CENC 加密 MP4"
            case .malformed(let detail):
                return "加密 MP4 结构异常：\(detail)"
            }
        }
    }

    // MARK: - PlayAuth (spade_a) -> AES key

    /// spade_a layout: base64 of [marker][scrambled tail]
    /// [tag]. tagLen = (b0^b1^b2) - '0'; the tail is
    /// bytes[1 ..< len-tagLen] and the tag is the last
    /// tagLen bytes xored with the two bytes before it.
    /// Beta34 (device log head=11, PlayAuth length 52):
    /// the PC player-info PlayAuth is the V1 family with a
    /// 2-char tag "11" and plaintext
    /// [versionLen hex digit][32 hex key][version], e.g.
    /// "1" + key + "1" — 34 chars, all hex. Beta32/33
    /// extraction only accepted a base36 key-length prefix
    /// ('w' = 32) or an exact 32/64 hex run, so this
    /// 34-char all-hex plaintext never yielded a key and
    /// playback fell through to previews / other sources.
    /// That was a code bug, not a dead route: the tag and
    /// length match the documented TT DRM layout exactly
    /// (cross-checked 2026-12-26 against the qishui-decrypt
    /// README and openhongguo's live-validated spade notes;
    /// reimplemented here, no code copied). The desktop
    /// cache variant ([base36 length][hex key]) is kept as
    /// a fallback. Unscramble byte i as
    /// (tail[i] ^ prev2[i] - delta) with virtual prev2
    /// seeds 0xfa, 0x55 and delta = 21 + popcount(i);
    /// V2 (tag app_v2/web_v2) swaps adjacent pairs first
    /// and also subtracts the rolling previous byte
    /// (0x55, 0x55, tail[1], tail[1], tail[3], ...).
    /// Native byte arithmetic wraps mod 256; mod 255 (the
    /// desktop-cache write-up) is tried next. Extraction
    /// is strict, so a wrong variant cannot slip through.
    static func key(fromPlayAuth playAuth: String) -> Data? {
        guard let parsed = parsePlayAuth(playAuth)
        else { return nil }
        let tail = parsed.tail
        var swapped = tail
        for index in stride(from: 0, to: tail.count - 1,
                            by: 2) {
            swapped.swapAt(index, index + 1)
        }
        let isV2 = parsed.head.hasPrefix("app_v2")
            || parsed.head.hasPrefix("web_v2")
        // (bytes, v2, sign, modulus), native shape first.
        let native: [([UInt8], Bool, Int, Int)] = isV2
            ? [(swapped, true, -1, 256),
               (swapped, true, -1, 255),
               (tail, false, -1, 256),
               (tail, false, -1, 255)]
            : [(tail, false, -1, 256),
               (tail, false, -1, 255),
               (swapped, true, -1, 256),
               (swapped, true, -1, 255)]
        let flipped: [([UInt8], Bool, Int, Int)] = isV2
            ? [(swapped, true, 1, 256),
               (tail, false, 1, 256)]
            : [(tail, false, 1, 256),
               (swapped, true, 1, 256)]
        for (bytes, v2, sign, modulus) in native + flipped {
            let plain = unscramble(bytes, v2: v2, sign: sign,
                                   modulus: modulus)
            if let key = extractKey(plain) { return key }
        }
        return nil
    }

    /// Decoded spade tag ("11" / "app_v2" / "web_v2" / ""),
    /// for variant selection and log diagnostics.
    static func playAuthHead(_ playAuth: String) -> String {
        parsePlayAuth(playAuth)?.head ?? "?"
    }

    private static func parsePlayAuth(
        _ playAuth: String
    ) -> (tail: [UInt8], head: String)? {
        var text = playAuth.trimmingCharacters(
            in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let raw = Data(base64Encoded: text),
              raw.count > 8 else { return nil }
        let bytes = [UInt8](raw)
        let headLength = Int(bytes[0] ^ bytes[1] ^ bytes[2]) - 48
        guard headLength >= 0,
              bytes.count - headLength - 1 > 8 else { return nil }
        let tail = Array(bytes[1..<(bytes.count - headLength)])
        var head = ""
        if headLength > 0 {
            let at = bytes.count - headLength
            guard at >= 2 else { return nil }
            let mask = bytes[at - 2] ^ bytes[at - 1]
            let decoded = bytes[at...].map { $0 ^ mask }
            head = String(bytes: decoded, encoding: .ascii) ?? ""
        }
        return (tail, head)
    }

    private static func unscramble(
        _ tail: [UInt8], v2: Bool, sign: Int, modulus: Int
    ) -> [UInt8] {
        var plain = [UInt8](repeating: 0, count: tail.count)
        for index in tail.indices {
            let prev2: UInt8 = index == 0 ? 0xfa
                : index == 1 ? 0x55 : tail[index - 2]
            var value = Int(tail[index] ^ prev2)
                + sign * (21 + index.nonzeroBitCount)
            if v2 {
                // Rolling previous byte: 0x55 for the first
                // pair, then tail[1], tail[1], tail[3], ...
                let rolling: UInt8 = index < 2 ? 0x55
                    : tail[index - 1 - (index % 2)]
                value -= Int(rolling)
            }
            plain[index] = UInt8(
                ((value % modulus) + modulus) % modulus)
        }
        return plain
    }

    private static func extractKey(_ plain: [UInt8]) -> Data? {
        guard let first = plain.first else { return nil }
        // PC / TT layout: [versionLen][hex key][version],
        // e.g. "1" + 32 hex + "1" (Beta34 device shape).
        if let versionLength = hexValue(first),
           versionLength >= 1,
           plain.count > 1 + versionLength {
            let keyCount = plain.count - 1 - versionLength
            if keyCount == 32 || keyCount == 64 {
                let hex = Array(plain[1...keyCount])
                let version = Array(plain[(keyCount + 1)...])
                if hex.allSatisfy({ hexValue($0) != nil }),
                   version.allSatisfy(isVersionByte),
                   let text = String(bytes: hex,
                                     encoding: .ascii),
                   let key = Data(hexString: text),
                   key.count == keyCount / 2 {
                    return key
                }
            }
        }
        // Desktop-cache layout: [base36 key length][hex key].
        if let length = base36Value(first),
           length == 32 || length == 64,
           plain.count >= 1 + length {
            let hex = Array(plain[1...length])
            if hex.allSatisfy({ hexValue($0) != nil }),
               let text = String(bytes: hex, encoding: .ascii),
               let key = Data(hexString: text),
               key.count == length / 2 {
                return key
            }
        }
        // Bare hex key with no framing.
        if plain.count == 32 || plain.count == 64,
           plain.allSatisfy({ hexValue($0) != nil }),
           let text = String(bytes: plain, encoding: .ascii) {
            return Data(hexString: text)
        }
        return nil
    }

    private static func isVersionByte(_ byte: UInt8) -> Bool {
        // Version suffixes are short ASCII tags ("1", ...).
        (48...57).contains(byte) || (65...90).contains(byte)
            || (97...122).contains(byte)
            || byte == 46 || byte == 95 || byte == 45
    }

    private static func hexValue(_ byte: UInt8) -> Int? {
        switch byte {
        case 48...57: return Int(byte - 48)
        case 97...102: return Int(byte - 97) + 10
        case 65...70: return Int(byte - 65) + 10
        default: return nil
        }
    }

    private static func base36Value(_ byte: UInt8) -> Int? {
        switch byte {
        case 48...57: return Int(byte - 48)
        case 97...122: return Int(byte - 97) + 10
        case 65...90: return Int(byte - 65) + 10
        default: return nil
        }
    }

    // MARK: - CENC MP4 decryption

    /// Decrypts a whole CENC MP4 in memory and returns a
    /// plain MP4 (enca patched back to mp4a/fLaC, sinf/senc/
    /// pssh neutralised to `free` so offsets never shift).
    /// Plain (unencrypted) input is returned unchanged.
    static func decrypt(_ data: Data, playAuth: String) throws
        -> Data {
        guard let key = key(fromPlayAuth: playAuth) else {
            throw DecryptError.badPlayAuth
        }
        return try decrypt(data, key: key)
    }

    static func decrypt(_ data: Data, key: Data) throws -> Data {
        var bytes = [UInt8](data)
        let boxes = try Box.parse(bytes, in: 0..<bytes.count)
        guard boxes.contains(where: { $0.type == "moov" }),
              boxes.contains(where: { $0.type == "mdat" })
        else { throw DecryptError.notEncryptedMP4 }
        guard let stbl = findBox("stbl", in: boxes, bytes: bytes)
        else { throw DecryptError.malformed("无 stbl") }
        let children = try Box.parse(
            bytes, in: stbl.contentRange)
        func child(_ type: String) -> Box? {
            children.first { $0.type == type }
        }
        // Sample sizes.
        guard let stsz = child("stsz") else {
            throw DecryptError.malformed("无 stsz")
        }
        let sizes = try sampleSizes(bytes, box: stsz)
        guard !sizes.isEmpty else {
            throw DecryptError.malformed("stsz 为空")
        }
        // Chunk offsets + sample-to-chunk map.
        let chunkOffsets: [Int]
        if let stco = child("stco") {
            chunkOffsets = try uint32List(bytes, box: stco)
                .map(Int.init)
        } else if let co64 = child("co64") {
            chunkOffsets = try uint64List(bytes, box: co64)
                .map { Int($0) }
        } else {
            throw DecryptError.malformed("无 stco/co64")
        }
        guard let stsc = child("stsc") else {
            throw DecryptError.malformed("无 stsc")
        }
        let offsets = try sampleOffsets(
            sizes: sizes, chunkOffsets: chunkOffsets,
            stsc: try stscEntries(bytes, box: stsc))
        // Per-sample IVs (and optional subsample ranges).
        guard let senc = child("senc") else {
            // No senc: not CENC-encrypted, hand back as-is.
            return data
        }
        let ivSize = defaultIVSize(bytes, stbl: stbl) ?? 8
        let entries = try sencEntries(
            bytes, box: senc, ivSize: ivSize)
        guard entries.count >= sizes.count else {
            throw DecryptError.malformed(
                "senc 条目 \(entries.count) < sample \(sizes.count)")
        }
        for index in sizes.indices {
            let start = offsets[index]
            let size = sizes[index]
            guard start >= 0, size >= 0,
                  start + size <= bytes.count else {
                throw DecryptError.malformed(
                    "sample \(index) 越界")
            }
            let entry = entries[index]
            if entry.subsamples.isEmpty {
                xorCTR(&bytes, range: start..<(start + size),
                       key: key, iv: entry.iv)
            } else {
                // Protected ranges form one CTR stream; clear
                // ranges pass through. Counter state carries
                // across ranges via a byte position.
                var position = 0
                var cursor = start
                for sub in entry.subsamples {
                    cursor += sub.clear
                    let range = cursor..<(cursor + sub.protected)
                    guard range.upperBound <= start + size
                    else {
                        throw DecryptError.malformed(
                            "subsample 越界")
                    }
                    xorCTR(&bytes, range: range, key: key,
                           iv: entry.iv, streamOffset: position)
                    position += sub.protected
                    cursor += sub.protected
                }
            }
        }
        patchBoxes(&bytes, boxes: boxes)
        return Data(bytes)
    }

    /// AES-CTR XOR over a byte range. Counter block is the
    /// IV in the high bytes (8-byte IV: low 8 zero; 16-byte
    /// IV: as-is), incremented as a 128-bit big-endian
    /// integer per block. `streamOffset` resumes mid-stream
    /// for subsample ranges.
    static func xorCTR(
        _ bytes: inout [UInt8], range: Range<Int>,
        key: Data, iv: [UInt8], streamOffset: Int = 0
    ) {
        guard !range.isEmpty else { return }
        var counter = [UInt8](repeating: 0, count: 16)
        let ivBytes = Array(iv.prefix(16))
        counter.replaceSubrange(0..<ivBytes.count,
                                with: ivBytes)
        let firstBlock = streamOffset / 16
        let skip = streamOffset % 16
        let blockCount = (skip + range.count + 15) / 16
        var counters = Data(count: blockCount * 16)
        for block in 0..<blockCount {
            var value = counter
            addBigEndian(&value, UInt64(firstBlock + block))
            counters.replaceSubrange(
                block * 16..<(block + 1) * 16, with: value)
        }
        guard let keystream = aesECBEncrypt(counters, key: key)
        else { return }
        let stream = [UInt8](keystream)
        for (offset, position) in range.enumerated() {
            bytes[position] ^= stream[skip + offset]
        }
    }

    private static func addBigEndian(
        _ block: inout [UInt8], _ value: UInt64
    ) {
        var carry = value
        var index = block.count - 1
        while carry > 0, index >= 0 {
            let sum = UInt64(block[index]) + (carry & 0xff)
            block[index] = UInt8(sum & 0xff)
            carry = (carry >> 8) + (sum >> 8)
            index -= 1
        }
    }

    private static func aesECBEncrypt(
        _ data: Data, key: Data
    ) -> Data? {
        var out = Data(count: data.count)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyPtr.baseAddress, key.count,
                        nil,
                        inPtr.baseAddress, data.count,
                        outPtr.baseAddress, outPtr.count,
                        &moved)
                }
            }
        }
        guard status == kCCSuccess, moved == data.count
        else { return nil }
        return out
    }

    // MARK: - Box parsing

    struct Box {
        var type: String
        var start: Int          // size field offset
        var contentStart: Int
        var end: Int
        var contentRange: Range<Int> { contentStart..<end }

        static func parse(
            _ bytes: [UInt8], in range: Range<Int>
        ) throws -> [Box] {
            var boxes: [Box] = []
            var cursor = range.lowerBound
            while cursor + 8 <= range.upperBound {
                var size = Int(uint32(bytes, at: cursor))
                let type = String(
                    bytes: bytes[(cursor + 4)..<(cursor + 8)],
                    encoding: .ascii) ?? ""
                var header = 8
                if size == 1 {
                    guard cursor + 16 <= range.upperBound
                    else { break }
                    size = Int(uint64(bytes, at: cursor + 8))
                    header = 16
                } else if size == 0 {
                    size = range.upperBound - cursor
                }
                guard size >= header,
                      cursor + size <= range.upperBound
                else { break }
                boxes.append(Box(
                    type: type, start: cursor,
                    contentStart: cursor + header,
                    end: cursor + size))
                cursor += size
            }
            return boxes
        }
    }

    private static let containerTypes: Set<String> = [
        "moov", "trak", "mdia", "minf", "stbl", "edts",
        "dinf", "udta", "sinf", "schi", "enca",
    ]

    private static func findBox(
        _ type: String, in boxes: [Box], bytes: [UInt8]
    ) -> Box? {
        for box in boxes {
            if box.type == type { return box }
            if containerTypes.contains(box.type) || box.type == "stsd" {
                // stsd carries version/flags + entry_count
                // before its sample entries; enca entries carry
                // 28 bytes of audio fields before child boxes.
                let skip = box.type == "stsd" ? 8 : 0
                let range = (box.contentStart + skip)..<box.end
                if range.lowerBound < range.upperBound,
                   let children = try? Box.parse(bytes, in: range),
                   let found = findBox(type, in: children,
                                       bytes: bytes) {
                    return found
                }
                if box.type == "enca" || type == "tenc" {
                    // enca child boxes sit after the audio
                    // sample-entry fields; scan for the type
                    // tag with a plausible size in front.
                    if let found = scanBox(type, in: box,
                                           bytes: bytes) {
                        return found
                    }
                }
            }
        }
        return nil
    }

    /// Finds a box by scanning for its type tag inside a
    /// parent whose children do not start at contentStart
    /// (enca audio fields). Size must fit inside the parent.
    private static func scanBox(
        _ type: String, in parent: Box, bytes: [UInt8]
    ) -> Box? {
        let needle = [UInt8](type.utf8)
        var cursor = parent.contentStart
        while cursor + 8 <= parent.end {
            if Array(bytes[(cursor + 4)..<(cursor + 8)]) == needle {
                let size = Int(uint32(bytes, at: cursor))
                if size >= 8, cursor + size <= parent.end {
                    return Box(type: type, start: cursor,
                               contentStart: cursor + 8,
                               end: cursor + size)
                }
            }
            cursor += 1
        }
        return nil
    }

    /// enca -> mp4a (or fLaC when a dfLa box rides inside),
    /// sinf/senc/pssh -> free. Same sizes, offsets intact.
    private static func patchBoxes(
        _ bytes: inout [UInt8], boxes: [Box]
    ) {
        func patch(_ box: Box) {
            switch box.type {
            case "enca":
                let inner = bytes[box.contentRange]
                let isFLAC = containsBoxType("dfLa", in: inner)
                writeType(&bytes, at: box.start + 4,
                          isFLAC ? "fLaC" : "mp4a")
                if let sinf = scanBox("sinf", in: box,
                                      bytes: bytes) {
                    writeType(&bytes, at: sinf.start + 4, "free")
                }
            case "moov", "trak", "mdia", "minf", "stbl",
                 "edts", "dinf", "udta", "stsd":
                let skip = box.type == "stsd" ? 8 : 0
                let range = (box.contentStart + skip)..<box.end
                if range.lowerBound < range.upperBound,
                   let children = try? Box.parse(
                       bytes, in: range) {
                    children.forEach(patch)
                }
            case "sinf", "senc", "pssh":
                writeType(&bytes, at: box.start + 4, "free")
            default:
                break
            }
        }
        boxes.forEach(patch)
    }

    private static func containsBoxType(
        _ type: String, in slice: ArraySlice<UInt8>
    ) -> Bool {
        let needle = [UInt8](type.utf8)
        guard slice.count >= needle.count else { return false }
        let array = Array(slice)
        for index in 0...(array.count - needle.count)
        where Array(array[index..<(index + needle.count)])
            == needle {
            return true
        }
        return false
    }

    private static func writeType(
        _ bytes: inout [UInt8], at offset: Int, _ type: String
    ) {
        for (index, byte) in type.utf8.enumerated() {
            bytes[offset + index] = byte
        }
    }

    // MARK: - Sample table readers

    private static func sampleSizes(
        _ bytes: [UInt8], box: Box
    ) throws -> [Int] {
        // stsz: version/flags, sample_size, sample_count.
        let base = box.contentStart
        guard base + 12 <= box.end else {
            throw DecryptError.malformed("stsz 太短")
        }
        let uniform = Int(uint32(bytes, at: base + 4))
        let count = Int(uint32(bytes, at: base + 8))
        if uniform > 0 {
            return [Int](repeating: uniform, count: count)
        }
        guard base + 12 + count * 4 <= box.end else {
            throw DecryptError.malformed("stsz 条目越界")
        }
        return (0..<count).map {
            Int(uint32(bytes, at: base + 12 + $0 * 4))
        }
    }

    private static func uint32List(
        _ bytes: [UInt8], box: Box
    ) throws -> [UInt32] {
        let base = box.contentStart
        guard base + 8 <= box.end else {
            throw DecryptError.malformed("\(box.type) 太短")
        }
        let count = Int(uint32(bytes, at: base + 4))
        guard base + 8 + count * 4 <= box.end else {
            throw DecryptError.malformed("\(box.type) 越界")
        }
        return (0..<count).map {
            uint32(bytes, at: base + 8 + $0 * 4)
        }
    }

    private static func uint64List(
        _ bytes: [UInt8], box: Box
    ) throws -> [UInt64] {
        let base = box.contentStart
        guard base + 8 <= box.end else {
            throw DecryptError.malformed("\(box.type) 太短")
        }
        let count = Int(uint32(bytes, at: base + 4))
        guard base + 8 + count * 8 <= box.end else {
            throw DecryptError.malformed("\(box.type) 越界")
        }
        return (0..<count).map {
            uint64(bytes, at: base + 8 + $0 * 8)
        }
    }

    private static func stscEntries(
        _ bytes: [UInt8], box: Box
    ) throws -> [(firstChunk: Int, samplesPerChunk: Int)] {
        let base = box.contentStart
        guard base + 8 <= box.end else {
            throw DecryptError.malformed("stsc 太短")
        }
        let count = Int(uint32(bytes, at: base + 4))
        guard base + 8 + count * 12 <= box.end else {
            throw DecryptError.malformed("stsc 越界")
        }
        return (0..<count).map { index in
            let at = base + 8 + index * 12
            return (Int(uint32(bytes, at: at)),
                    Int(uint32(bytes, at: at + 4)))
        }
    }

    private static func sampleOffsets(
        sizes: [Int], chunkOffsets: [Int],
        stsc: [(firstChunk: Int, samplesPerChunk: Int)]
    ) throws -> [Int] {
        guard !chunkOffsets.isEmpty, !stsc.isEmpty else {
            throw DecryptError.malformed("chunk 表为空")
        }
        var offsets: [Int] = []
        var sample = 0
        for chunkIndex in chunkOffsets.indices {
            let chunkNumber = chunkIndex + 1
            let perChunk = stsc.last {
                $0.firstChunk <= chunkNumber
            }?.samplesPerChunk ?? 0
            var cursor = chunkOffsets[chunkIndex]
            for _ in 0..<perChunk {
                guard sample < sizes.count else { break }
                offsets.append(cursor)
                cursor += sizes[sample]
                sample += 1
            }
            if sample >= sizes.count { break }
        }
        guard offsets.count == sizes.count else {
            throw DecryptError.malformed(
                "sample 偏移 \(offsets.count)/\(sizes.count)")
        }
        return offsets
    }

    struct SencEntry {
        var iv: [UInt8]
        var subsamples: [(clear: Int, protected: Int)] = []
    }

    private static func sencEntries(
        _ bytes: [UInt8], box: Box, ivSize: Int
    ) throws -> [SencEntry] {
        // senc: version/flags, sample_count, then per sample
        // IV (+ subsample table when flags & 1).
        let base = box.contentStart
        guard base + 8 <= box.end else {
            throw DecryptError.malformed("senc 太短")
        }
        let flags = uint32(bytes, at: base) & 0xffffff
        let count = Int(uint32(bytes, at: base + 4))
        var cursor = base + 8
        var entries: [SencEntry] = []
        for _ in 0..<count {
            guard cursor + ivSize <= box.end else {
                throw DecryptError.malformed("senc IV 越界")
            }
            var entry = SencEntry(
                iv: Array(bytes[cursor..<(cursor + ivSize)]))
            cursor += ivSize
            if flags & 1 != 0 {
                guard cursor + 2 <= box.end else {
                    throw DecryptError.malformed(
                        "senc subsample 越界")
                }
                let subCount = Int(uint16(bytes, at: cursor))
                cursor += 2
                for _ in 0..<subCount {
                    guard cursor + 6 <= box.end else {
                        throw DecryptError.malformed(
                            "senc subsample 越界")
                    }
                    entry.subsamples.append((
                        Int(uint16(bytes, at: cursor)),
                        Int(uint32(bytes, at: cursor + 2))))
                    cursor += 6
                }
            }
            entries.append(entry)
        }
        return entries
    }

    /// tenc default_Per_Sample_IV_Size inside stsd>enca>sinf>
    /// schi. Version 0: reserved(1)+isProtected(1)+IVSize(1);
    /// version 1 adds a pattern byte before isProtected.
    private static func defaultIVSize(
        _ bytes: [UInt8], stbl: Box
    ) -> Int? {
        guard let tenc = findBox(
            "tenc", in: [stbl], bytes: bytes)
        else { return nil }
        let base = tenc.contentStart
        guard base + 8 <= tenc.end else { return nil }
        let version = bytes[base]
        let at = base + 4 + (version == 0 ? 2 : 3)
        guard at < tenc.end else { return nil }
        let size = Int(bytes[at])
        return size == 8 || size == 16 ? size : nil
    }

    // MARK: - Big-endian readers

    static func uint16(_ bytes: [UInt8], at offset: Int)
        -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    static func uint32(_ bytes: [UInt8], at offset: Int)
        -> UInt32 {
        UInt32(bytes[offset]) << 24
            | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }

    static func uint64(_ bytes: [UInt8], at offset: Int)
        -> UInt64 {
        UInt64(uint32(bytes, at: offset)) << 32
            | UInt64(uint32(bytes, at: offset + 4))
    }
}

extension Data {
    init?(hexString: String) {
        let chars = Array(hexString)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        var index = 0
        while index < chars.count {
            guard let value = UInt8(
                String(chars[index...index + 1]), radix: 16)
            else { return nil }
            bytes.append(value)
            index += 2
        }
        self.init(bytes)
    }
}
