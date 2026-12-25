import Foundation

struct ArtistRef: Codable, Hashable, Identifiable {
    let id: Int
    let name: String

    init(id: Int, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? 0
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
    }
}

struct AlbumRef: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picUrl: String?

    init(id: Int, name: String, picUrl: String?) {
        self.id = id
        self.name = name
        self.picUrl = picUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? 0
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        picUrl = try? c.decode(String.self, forKey: .picUrl)
    }
}

/// A unified track model that decodes both the "v3" song shape (`ar`/`al`/`dt`)
/// and the legacy shape (`artists`/`album`/`duration`).
struct Track: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let artists: [ArtistRef]
    let album: AlbumRef
    let durationMS: Int
    let alias: [String]
    let transNames: [String]
    let fee: Int
    let mvID: Int
    let trackNo: Int
    let disc: String?
    let noCopyright: Bool
    /// Cloud-disk song marker (`pc` field present).
    let isCloud: Bool
    /// Some endpoints (cloudsearch, FM) embed the privilege in the track itself.
    let embeddedPrivilege: TrackPrivilege?
    /// Set only for imported local files (stage 2): the file name inside
    /// `LocalMusicStore`'s directory. Local tracks carry a negative `id`
    /// (stable hash of the file name) so they can never collide with a
    /// NetEase song id in queues, caches or scrobbles.
    let localFileName: String?
    /// Set only for tracks owned by another platform (stage 5): QQ Music
    /// or a plugin platform. Platform tracks carry a negative `id` from a
    /// range disjoint from local files (see `platformTrackID`), and their
    /// stream URL is resolved by the owning platform, never NetEase.
    let platformRef: PlatformTrackRef?

    var isLocal: Bool { localFileName != nil }
    var isPlatform: Bool { platformRef != nil }

    var artistNames: String { artists.map(\.name).joined(separator: " / ") }
    var duration: TimeInterval { TimeInterval(durationMS) / 1000 }
    var subtitle: String? { transNames.first ?? alias.first }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case ar, artists
        case al, album
        case dt, duration
        case alia, alias
        case tns, fee, mv, no, cd, noCopyrightRcmd, pc, privilege
        case kiteLocalFile, kitePlatformRef
    }

    /// A track backed by an imported local file. The id is a negative
    /// FNV-1a hash of the file name: stable across launches and queue
    /// persistence, and disjoint from NetEase's positive ids.
    init(localFileName: String, name: String, artist: String,
         album: String, durationMS: Int) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in localFileName.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        id = -Int(hash & 0x3fff_ffff_ffff_ffff) - 1
        self.name = name
        artists = artist.isEmpty ? [] : [ArtistRef(id: 0, name: artist)]
        self.album = AlbumRef(id: 0, name: album, picUrl: nil)
        self.durationMS = durationMS
        alias = []
        transNames = []
        fee = 0
        mvID = 0
        trackNo = 0
        disc = nil
        noCopyright = false
        isCloud = false
        embeddedPrivilege = nil
        self.localFileName = localFileName
        platformRef = nil
    }

    /// Negative id space for platform tracks: below `-2^62`, while local
    /// files occupy `[-2^62, -1]` and NetEase ids are positive, so the
    /// three can never collide in queues, caches or scrobbles.
    static func platformTrackID(platformID: String, trackID: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "platform\0\(platformID)\0\(trackID)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return -Int(1) << 62 - Int(hash & 0x1fff_ffff_ffff_ffff) - 1
    }

    /// A track owned by QQ Music or a plugin platform (stage 5).
    init(platformRef: PlatformTrackRef) {
        id = Self.platformTrackID(platformID: platformRef.platformID,
                                  trackID: platformRef.trackID)
        name = platformRef.title
        artists = platformRef.artist.isEmpty
            ? [] : [ArtistRef(id: 0, name: platformRef.artist)]
        album = AlbumRef(id: 0, name: platformRef.album ?? "",
                         picUrl: platformRef.coverURL)
        durationMS = platformRef.durationMS ?? 0
        alias = []
        transNames = []
        fee = 0
        mvID = 0
        trackNo = 0
        disc = nil
        noCopyright = false
        isCloud = false
        embeddedPrivilege = nil
        localFileName = nil
        self.platformRef = platformRef
    }

    /// A NetEase track rebuilt from stored metadata (listening-report
    /// history keeps only id/name/artists/artwork, not the full track).
    init(restoredID: Int, name: String, artistNames: String,
         albumName: String, artworkURL: String?, durationMS: Int) {
        id = restoredID
        self.name = name
        artists = artistNames.isEmpty ? [] : artistNames
            .components(separatedBy: " / ")
            .filter { !$0.isEmpty }
            .map { ArtistRef(id: 0, name: $0) }
        album = AlbumRef(id: 0, name: albumName, picUrl: artworkURL)
        self.durationMS = durationMS
        alias = []
        transNames = []
        fee = 0
        mvID = 0
        trackNo = 0
        disc = nil
        noCopyright = false
        isCloud = false
        embeddedPrivilege = nil
        localFileName = nil
        platformRef = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        artists = (try? c.decode([ArtistRef].self, forKey: .ar))
            ?? (try? c.decode([ArtistRef].self, forKey: .artists)) ?? []
        album = (try? c.decode(AlbumRef.self, forKey: .al))
            ?? (try? c.decode(AlbumRef.self, forKey: .album))
            ?? AlbumRef(id: 0, name: "", picUrl: nil)
        durationMS = (try? c.decode(Int.self, forKey: .dt))
            ?? (try? c.decode(Int.self, forKey: .duration)) ?? 0
        alias = (try? c.decode([String].self, forKey: .alia))
            ?? (try? c.decode([String].self, forKey: .alias)) ?? []
        transNames = (try? c.decode([String].self, forKey: .tns)) ?? []
        fee = (try? c.decode(Int.self, forKey: .fee)) ?? 0
        mvID = (try? c.decode(Int.self, forKey: .mv)) ?? 0
        trackNo = (try? c.decode(Int.self, forKey: .no)) ?? 0
        disc = try? c.decode(String.self, forKey: .cd)
        noCopyright = c.contains(.noCopyrightRcmd)
            && (try? c.decodeNil(forKey: .noCopyrightRcmd)) == false
        isCloud = c.contains(.pc) && (try? c.decodeNil(forKey: .pc)) == false
        embeddedPrivilege = try? c.decode(TrackPrivilege.self, forKey: .privilege)
        localFileName = try? c.decode(String.self, forKey: .kiteLocalFile)
        platformRef = try? c.decode(PlatformTrackRef.self, forKey: .kitePlatformRef)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(artists, forKey: .ar)
        try c.encode(album, forKey: .al)
        try c.encode(durationMS, forKey: .dt)
        try c.encode(alias, forKey: .alia)
        try c.encode(transNames, forKey: .tns)
        try c.encode(fee, forKey: .fee)
        try c.encode(mvID, forKey: .mv)
        try c.encode(trackNo, forKey: .no)
        try c.encodeIfPresent(disc, forKey: .cd)
        if isCloud { try c.encode([String: String](), forKey: .pc) }
        if noCopyright { try c.encode([String: String](), forKey: .noCopyrightRcmd) }
        try c.encodeIfPresent(embeddedPrivilege, forKey: .privilege)
        try c.encodeIfPresent(localFileName, forKey: .kiteLocalFile)
        try c.encodeIfPresent(platformRef, forKey: .kitePlatformRef)
    }
}

/// Playability flags per track, returned in parallel `privileges` arrays.
struct TrackPrivilege: Codable, Hashable {
    let id: Int
    let fee: Int?
    let pl: Int?
    let st: Int?
    let cs: Bool?
    let maxbr: Int?
}

enum TrackPlayability: Hashable {
    case playable
    case vipOnly
    case paidAlbum
    case noCopyright
    case delisted

    var reason: String? {
        switch self {
        case .playable: return nil
        case .vipOnly: return String(localized: "VIP 专属")
        case .paidAlbum: return String(localized: "付费专辑")
        case .noCopyright: return String(localized: "无版权")
        case .delisted: return String(localized: "已下架")
        }
    }
}

extension Track {
    /// Mirrors YesPlayMusic's `isTrackPlayable` decision chain,
    /// with the VIP check widened to cover 黑胶 SVIP (vipType 110 etc).
    func playability(privilege: TrackPrivilege?, isLoggedIn: Bool, vipType: Int) -> TrackPlayability {
        if isLocal || isPlatform { return .playable }
        let privilege = privilege ?? embeddedPrivilege
        if let pl = privilege?.pl, pl > 0 { return .playable }
        if isLoggedIn, privilege?.cs == true { return .playable }
        let effectiveFee = privilege?.fee ?? fee
        if effectiveFee == 1 {
            return vipType > 0 ? .playable : .vipOnly
        }
        if effectiveFee == 4 { return .paidAlbum }
        if noCopyright { return .noCopyright }
        if let st = privilege?.st, st < 0, isLoggedIn { return .delisted }
        return .playable
    }
}

extension Array where Element == Track {
    @discardableResult
    mutating func replaceRecommendation(_ rejected: Track, with replacement: Track) -> Bool {
        guard let index = firstIndex(where: { $0.id == rejected.id }),
              replacement.id != rejected.id,
              !contains(where: { $0.id == replacement.id }) else { return false }
        self[index] = replacement
        return true
    }
}
