import CommonCrypto
import Foundation
import Testing
@testable import KiteCore

@Suite("Beta34: Soda CENC full-track decryption")
struct SodaDecryptTests {
    /// Inverse of the spade_a scramble, to mint a PlayAuth
    /// for a known key: plaintext is base36 length ('w'=32)
    /// + hex key; tail[i] = ((plain[i]+21+popcount(i)) % 255)
    /// ^ prev2[i]; marker byte chosen for headLength 0.
    private func playAuth(forKeyHex hex: String) -> String {
        let plain = [UInt8]("w\(hex)".utf8)
        var tail = [UInt8](repeating: 0, count: plain.count)
        for index in plain.indices {
            let prev2: UInt8 = index == 0 ? 0xfa
                : index == 1 ? 0x55 : tail[index - 2]
            tail[index] = UInt8(
                (Int(plain[index]) + 21
                 + index.nonzeroBitCount) % 255) ^ prev2
        }
        let marker = tail[0] ^ tail[1] ^ 48
        return Data([marker] + tail).base64EncodedString()
    }

    @Test("PlayAuth decodes to the AES key")
    func spade() {
        let hex = "681abcf2dd0840a08eeda68c2876d6d4"
        let key = SodaAudioDecryptor.key(
            fromPlayAuth: playAuth(forKeyHex: hex))
        #expect(key == Data(hexString: hex))
        #expect(SodaAudioDecryptor.key(
            fromPlayAuth: "not-base64!!") == nil)
    }


    /// Beta34: PC player-info shape from the device log
    /// (head=11, PlayAuth length 52): tag "11", plaintext
    /// "1" + 32 hex key + "1". Beta32/33 extraction only
    /// knew the base36-length layout, so this all-hex
    /// 34-char plaintext never yielded a key.
    private func playAuthPC(forKeyHex hex: String) -> String {
        let plain = [UInt8]("1\(hex)1".utf8)
        var tail = [UInt8](repeating: 0, count: plain.count)
        for index in plain.indices {
            let prev2: UInt8 = index == 0 ? 0xfa
                : index == 1 ? 0x55 : tail[index - 2]
            tail[index] = UInt8(
                (Int(plain[index]) + 21
                 + index.nonzeroBitCount) % 256) ^ prev2
        }
        let tag = [UInt8]("11".utf8)
        let mask = tail[tail.count - 2] ^ tail[tail.count - 1]
        let encodedTag = tag.map { $0 ^ mask }
        let marker = tail[0] ^ tail[1] ^ UInt8(48 + tag.count)
        return Data([marker] + tail + encodedTag)
            .base64EncodedString()
    }

    @Test("PC PlayAuth (head 11, length 52) decodes to the AES key")
    func spadePC() {
        let hex = "681abcf2dd0840a08eeda68c2876d6d4"
        let auth = playAuthPC(forKeyHex: hex)
        #expect(auth.count == 52)
        #expect(SodaAudioDecryptor.playAuthHead(auth) == "11")
        #expect(SodaAudioDecryptor.key(fromPlayAuth: auth)
                == Data(hexString: hex))
    }

    /// Beta34: V2 spade (tag web_v2): adjacent pairs
    /// swapped, transform also subtracts the rolling
    /// previous byte (0x55, 0x55, tail[1], tail[1], ...),
    /// plaintext in the same version-framed layout.
    private func playAuthV2(forKeyHex hex: String) -> String {
        let plain = [UInt8]("1\(hex)1".utf8)
        var swapped = [UInt8](repeating: 0, count: plain.count)
        for index in plain.indices {
            let prev2: UInt8 = index == 0 ? 0xfa
                : index == 1 ? 0x55 : swapped[index - 2]
            let rolling: UInt8 = index < 2 ? 0x55
                : swapped[index - 1 - (index % 2)]
            let value = (Int(plain[index]) + 21
                + index.nonzeroBitCount + Int(rolling)) % 256
            swapped[index] = UInt8(value) ^ prev2
        }
        var tail = swapped
        for index in stride(from: 0, to: tail.count - 1,
                            by: 2) {
            tail.swapAt(index, index + 1)
        }
        let head = [UInt8]("web_v2".utf8)
        let mask = tail[tail.count - 2] ^ tail[tail.count - 1]
        let encodedHead = head.map { $0 ^ mask }
        let marker = tail[0] ^ tail[1] ^ UInt8(48 + head.count)
        return Data([marker] + tail + encodedHead)
            .base64EncodedString()
    }

    @Test("V2 PlayAuth decodes to the AES key")
    func spadeV2() {
        let hex = "681abcf2dd0840a08eeda68c2876d6d4"
        let auth = playAuthV2(forKeyHex: hex)
        #expect(SodaAudioDecryptor.playAuthHead(auth)
                == "web_v2")
        #expect(SodaAudioDecryptor.key(fromPlayAuth: auth)
                == Data(hexString: hex))
    }

    @Test("PlayInfo entry keeps its PlayAuth; plain URL view hides ciphertext")
    func playInfoStream() throws {
        let json = """
        {"Result":{"Data":{"PlayInfoList":[
          {"MainPlayUrl":"https://cdn.example.com/low.m4a",
           "Bitrate":64000,"PlayAuth":"","EncryptionMethod":""},
          {"MainPlayUrl":"https://cdn.example.com/full.m4a",
           "Bitrate":320000,"PlayAuth":"c3BhZGU=",
           "EncryptionMethod":"cenc-aes-ctr"}
        ]}}}
        """
        let stream = try #require(
            SodaMusicClient.parsePlayableStream(Data(json.utf8)))
        #expect(stream.url.absoluteString
                == "https://cdn.example.com/full.m4a")
        #expect(stream.playAuth == "c3BhZGU=")
        // Callers that cannot decrypt must not get ciphertext.
        #expect(SodaMusicClient.parsePlayableURL(
            Data(json.utf8)) == nil)
    }

    // MARK: - Minimal CENC MP4 fixture

    private func box(_ type: String, _ payload: [UInt8])
        -> [UInt8] {
        let size = payload.count + 8
        return [UInt8(size >> 24 & 0xff), UInt8(size >> 16 & 0xff),
                UInt8(size >> 8 & 0xff), UInt8(size & 0xff)]
            + [UInt8](type.utf8) + payload
    }

    private func u32(_ value: Int) -> [UInt8] {
        [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff),
         UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
    }

    private func aesECB(_ data: [UInt8], key: [UInt8])
        -> [UInt8] {
        var out = Data(count: data.count)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            Data(data).withUnsafeBytes { inPtr in
                Data(key).withUnsafeBytes { keyPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyPtr.baseAddress, key.count, nil,
                        inPtr.baseAddress, data.count,
                        outPtr.baseAddress, outPtr.count, &moved)
                }
            }
        }
        #expect(status == kCCSuccess)
        #expect(moved == data.count)
        return [UInt8](out)
    }

    @Test("CENC MP4 decrypts samples and patches enca to mp4a")
    func cenc() throws {
        let keyHex = "000102030405060708090a0b0c0d0e0f"
        let key = [UInt8](Data(hexString: keyHex)!)
        let iv: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let plainSample = [UInt8](repeating: 0x61, count: 40)
        // CTR keystream: counter = IV high, low zero, BE +1.
        var keystream: [UInt8] = []
        for block in 0..<3 {
            var counter = iv + [UInt8](repeating: 0, count: 8)
            counter[15] = UInt8(block)
            keystream += aesECB(counter, key: key)
        }
        let cipherSample = zip(plainSample, keystream)
            .map { $0 ^ $1 }

        // stsd > enca (28 audio fields + sinf>schi>tenc)
        let tenc = box("tenc",
                       [0, 0, 0, 0, 0, 1, 8] + [UInt8](
                           repeating: 0, count: 16))
        let sinf = box("sinf", box("schi", tenc))
        let enca = box("enca",
                       [UInt8](repeating: 0, count: 28) + sinf)
        let stsd = box("stsd", u32(0) + u32(1) + enca)
        let stsz = box("stsz", u32(0) + u32(0) + u32(1)
                       + u32(plainSample.count))
        let stsc = box("stsc", u32(0) + u32(1)
                       + u32(1) + u32(1) + u32(1))
        // Chunk offset patched after layout is known.
        func assemble(chunkOffset: Int) -> [UInt8] {
            let stco = box("stco", u32(0) + u32(1)
                           + u32(chunkOffset))
            let senc = box("senc", u32(0) + u32(1) + iv)
            let stbl = box("stbl",
                           stsd + stsz + stsc + stco + senc)
            let moov = box("moov", box("trak", box(
                "mdia", box("minf", stbl))))
            let ftyp = box("ftyp", [UInt8]("M4A ".utf8)
                           + u32(0) + [UInt8]("M4A ".utf8))
            return ftyp + moov + box("mdat", cipherSample)
        }
        let probe = assemble(chunkOffset: 0)
        let mdatStart = probe.count - cipherSample.count
        let encrypted = Data(assemble(chunkOffset: mdatStart))

        let decrypted = try SodaAudioDecryptor.decrypt(
            encrypted, playAuth: playAuth(forKeyHex: keyHex))
        let bytes = [UInt8](decrypted)
        #expect(Array(bytes[mdatStart...]) == plainSample)
        let text = String(bytes: bytes, encoding: .isoLatin1)!
        #expect(text.contains("mp4a"))
        #expect(!text.contains("enca"))
        #expect(!text.contains("senc"))
        #expect(!text.contains("sinf"))
    }
}
