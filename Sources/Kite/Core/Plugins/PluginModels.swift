import Foundation

/// Stage 4 (iOS entries): plugin system models.
///
/// A plugin is a single JavaScript file. Kite has no third-party unzip
/// dependency and iOS ships no public zip reader, so the import format is
/// deliberately one `.js` script whose manifest is embedded in a header
/// comment (see `PluginManifest.parse(script:)`), instead of a `.kiteplugin`
/// zip archive. lx-music style custom-source scripts (which already are
/// single `.js` files with a `@name` header) import through the same path.
///
/// Plugins are untrusted input: manifests decode tolerantly, identifiers are
/// sanitised before they ever touch the file system, and scripts only run
/// inside `PluginRuntime`'s sandbox.

enum PluginCapability: String, Codable, CaseIterable, Hashable {
    case audioSource
    case search
    case playlist
    case comments
    case lyrics

    var displayName: String {
        switch self {
        case .audioSource: return String(localized: "音源")
        case .search: return String(localized: "搜索")
        case .playlist: return String(localized: "歌单")
        case .comments: return String(localized: "评论")
        case .lyrics: return String(localized: "歌词")
        }
    }
}

/// Where an installed script came from: a native Kite plugin declaring a
/// JSON manifest, or an lx-music style custom-source script.
enum PluginOrigin: String, Codable, Hashable {
    case kitePlugin
    case lxCustomSource

    var displayName: String {
        switch self {
        case .kitePlugin: return String(localized: "Pinely 插件")
        case .lxCustomSource: return String(localized: "自定义音源脚本")
        }
    }
}

struct PluginManifest: Codable, Hashable {
    var id: String
    var name: String
    var version: String
    var author: String
    var description: String?
    var homepage: String?
    var capabilities: [PluginCapability]
    /// Host API version the script targets. Only 1 exists so far; unknown
    /// future values still install, they just may not run every handler.
    var apiVersion: Int

    init(id: String, name: String, version: String = "1.0", author: String = "",
         description: String? = nil, homepage: String? = nil,
         capabilities: [PluginCapability] = [.audioSource], apiVersion: Int = 1) {
        self.id = Self.sanitizedID(id, fallbackName: name)
        self.name = name.isEmpty ? self.id : name
        self.version = version.isEmpty ? "1.0" : version
        self.author = author
        self.description = description
        self.homepage = homepage
        self.capabilities = capabilities
        self.apiVersion = apiVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, author, description, homepage, capabilities, apiVersion
    }

    /// Tolerant decoding: missing fields get defaults, unknown capability
    /// strings are dropped, numbers arriving as strings are accepted.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = (try? container.decode(String.self, forKey: .name)) ?? ""
        let rawID = (try? container.decode(String.self, forKey: .id)) ?? ""
        id = Self.sanitizedID(rawID, fallbackName: name)
        self.name = name.isEmpty ? id : name
        if let version = try? container.decode(String.self, forKey: .version), !version.isEmpty {
            self.version = version
        } else if let version = try? container.decode(Double.self, forKey: .version) {
            self.version = String(version)
        } else {
            version = "1.0"
        }
        author = (try? container.decode(String.self, forKey: .author)) ?? ""
        description = try? container.decode(String.self, forKey: .description)
        homepage = try? container.decode(String.self, forKey: .homepage)
        let rawCapabilities = (try? container.decode([String].self, forKey: .capabilities)) ?? []
        var seen = Set<PluginCapability>()
        capabilities = rawCapabilities.compactMap(PluginCapability.init(rawValue:))
            .filter { seen.insert($0).inserted }
        if capabilities.isEmpty { capabilities = [.audioSource] }
        apiVersion = (try? container.decode(Int.self, forKey: .apiVersion)) ?? 1
    }

    /// File-system-safe identifier: lowercase ASCII letters, digits, `.`,
    /// `_`, `-`; anything else collapses to `-`. Falls back to a stable
    /// hash of the display name so CJK-only names still get a usable id.
    static func sanitizedID(_ raw: String, fallbackName: String = "") -> String {
        var result = ""
        for scalar in raw.lowercased().unicodeScalars {
            if ("a"..."z").contains(Character(scalar)) || ("0"..."9").contains(Character(scalar))
                || scalar == "." || scalar == "_" || scalar == "-" {
                result.unicodeScalars.append(scalar)
            } else if !result.isEmpty, !result.hasSuffix("-") {
                result.append("-")
            }
        }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        if result.count > 64 { result = String(result.prefix(64)) }
        if result.isEmpty {
            // FNV-1a over the fallback name, same scheme as local tracks.
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in fallbackName.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x0000_0100_0000_01b3
            }
            result = "plugin-\(String(hash, radix: 16))"
        }
        return result
    }

    // MARK: - Script header parsing

    /// Extracts the manifest embedded in a script, if any.
    ///
    /// Native Kite plugins declare JSON in a block comment:
    /// `/* kite-plugin { "id": "…", "name": "…", "capabilities": ["audioSource"] } */`
    /// lx-music scripts declare `@name` / `@version` / `@author` /
    /// `@description` lines in their header comment; those map onto a
    /// manifest with the `audioSource` capability.
    static func parse(script: String) -> (manifest: PluginManifest, origin: PluginOrigin)? {
        if let json = embeddedManifestJSON(in: script),
           let manifest = try? JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8)) {
            return (manifest, .kitePlugin)
        }
        if let fields = lxHeaderFields(in: script), let name = fields["name"], !name.isEmpty {
            let manifest = PluginManifest(
                id: fields["id"] ?? name,
                name: name,
                version: fields["version"] ?? "1.0",
                author: fields["author"] ?? "",
                description: fields["description"],
                homepage: fields["homepage"],
                capabilities: [.audioSource]
            )
            return (manifest, .lxCustomSource)
        }
        return nil
    }

    /// Whether a script speaks the lx-music host protocol. Used at runtime
    /// to decide which host object to inject; the header alone is not
    /// proof, so also look for the `lx.` namespace usage.
    static func looksLikeLXScript(_ script: String) -> Bool {
        script.contains("lx.on") || script.contains("lx.send")
            || script.contains("globalThis.lx") || script.contains("EVENT_NAMES")
    }

    private static func embeddedManifestJSON(in script: String) -> String? {
        guard let marker = script.range(of: "kite-plugin") else { return nil }
        let rest = script[marker.upperBound...]
        guard let open = rest.firstIndex(of: "{") else { return nil }
        // Balance braces, ignoring those inside strings.
        var depth = 0
        var inString = false
        var escaped = false
        var index = open
        while index < rest.endIndex {
            let character = rest[index]
            if escaped {
                escaped = false
            } else if character == "\\", inString {
                escaped = true
            } else if character == "\"" {
                inString.toggle()
            } else if !inString {
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(rest[open...index])
                    }
                }
            }
            index = rest.index(after: index)
        }
        return nil
    }

    /// `@key value` lines from the leading block comment (lx convention).
    private static func lxHeaderFields(in script: String) -> [String: String]? {
        let head = String(script.prefix(4_000))
        guard head.contains("@name") else { return nil }
        var fields: [String: String] = [:]
        for line in head.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t/*"))
            guard trimmed.hasPrefix("@") else { continue }
            let parts = trimmed.dropFirst().split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if fields[key] == nil, !value.isEmpty {
                fields[key] = value
            }
        }
        return fields.isEmpty ? nil : fields
    }
}

struct InstalledPlugin: Codable, Identifiable, Hashable {
    var manifest: PluginManifest
    var origin: PluginOrigin
    /// Script file name inside the plugins directory (`<id>.js`).
    var fileName: String
    /// Newly imported plugins start disabled; the user opts in per plugin.
    var isEnabled: Bool
    var installedAt: Date

    var id: String { manifest.id }
}

/// Where plugin audio sources sit in the gray-track resolution chain.
/// The official NetEase URL always comes first; this only orders the
/// fallbacks after it.
enum PluginSourcePriority: String, Codable, CaseIterable, Identifiable {
    /// 官方 → 内置解灰 → 插件音源 (default).
    case afterBuiltin
    /// 官方 → 插件音源 → 内置解灰.
    case beforeBuiltin

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .afterBuiltin: return String(localized: "内置音源优先")
        case .beforeBuiltin: return String(localized: "插件音源优先")
        }
    }

    /// Pure ordering used by the resolver and covered by tests: given the
    /// steps that are actually available, return them in attempt order.
    static func attemptOrder(priority: PluginSourcePriority,
                             builtinAvailable: Bool,
                             pluginAvailable: Bool) -> [AudioSourceStep] {
        switch (builtinAvailable, pluginAvailable) {
        case (false, false): return []
        case (true, false): return [.builtin]
        case (false, true): return [.plugin]
        case (true, true):
            return priority == .beforeBuiltin ? [.plugin, .builtin] : [.builtin, .plugin]
        }
    }
}

enum AudioSourceStep: Equatable {
    case builtin
    case plugin
}

/// A stream URL a plugin resolved for a track.
struct PluginResolvedSource: Equatable {
    let pluginID: String
    let displayName: String
    let url: URL
}

// MARK: - Stage 5 platform capability models
//
// Request/result shapes for multi-platform aggregation. Stage 4 only lands
// the models and the plugin adapter (`PluginRuntime.platformRequest`);
// the aggregate UI arrives in stage 5.

/// A track as another platform knows it. `platformID` is the plugin id
/// (or a built-in platform key); `trackID` is opaque to Kite.
struct PlatformTrackRef: Codable, Hashable, Identifiable {
    var platformID: String
    var trackID: String
    var title: String
    var artist: String
    var album: String?
    var durationMS: Int?
    var coverURL: String?
    /// Platform-specific extras Kite may need later (QQ numeric song id /
    /// media mid for comments and vkey). Opaque to generic code.
    var extra: [String: String]? = nil

    var id: String { "\(platformID):\(trackID)" }

    private enum CodingKeys: String, CodingKey {
        case platformID, trackID, title, artist, album, durationMS, coverURL, extra
    }

    init(platformID: String, trackID: String, title: String, artist: String,
         album: String? = nil, durationMS: Int? = nil, coverURL: String? = nil,
         extra: [String: String]? = nil) {
        self.platformID = platformID
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMS = durationMS
        self.coverURL = coverURL
        self.extra = extra
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platformID = (try? c.decode(String.self, forKey: .platformID)) ?? ""
        trackID = (try? c.decode(String.self, forKey: .trackID))
            ?? (try? c.decode(Int.self, forKey: .trackID)).map(String.init) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        album = try? c.decode(String.self, forKey: .album)
        durationMS = try? c.decode(Int.self, forKey: .durationMS)
        coverURL = try? c.decode(String.self, forKey: .coverURL)
        extra = try? c.decode([String: String].self, forKey: .extra)
    }
}

struct PlatformPlaylistRef: Codable, Hashable, Identifiable {
    var platformID: String
    var playlistID: String
    var title: String
    var coverURL: String?
    var trackCount: Int?

    var id: String { "\(platformID):\(playlistID)" }

    private enum CodingKeys: String, CodingKey {
        case platformID, playlistID, title, coverURL, trackCount
    }

    init(platformID: String, playlistID: String, title: String,
         coverURL: String? = nil, trackCount: Int? = nil) {
        self.platformID = platformID
        self.playlistID = playlistID
        self.title = title
        self.coverURL = coverURL
        self.trackCount = trackCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platformID = (try? c.decode(String.self, forKey: .platformID)) ?? ""
        playlistID = (try? c.decode(String.self, forKey: .playlistID))
            ?? (try? c.decode(Int.self, forKey: .playlistID)).map(String.init) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        coverURL = try? c.decode(String.self, forKey: .coverURL)
        trackCount = try? c.decode(Int.self, forKey: .trackCount)
    }
}

struct PlatformSearchRequest: Codable, Hashable {
    var keyword: String
    var page: Int = 1
    var pageSize: Int = 30
}

/// Beta17: QQ/汽水 search tabs, same five as NetEase search.
enum PlatformSearchCategory: String, CaseIterable, Identifiable {
    case all = "综合"
    case songs = "单曲"
    case artists = "歌手"
    case albums = "专辑"
    case playlists = "歌单"
    var id: String { rawValue }
}

/// An artist as another platform knows it (Beta17 categorized
/// QQ/汽水 search: 综合/单曲/歌手/专辑/歌单 like NetEase).
struct PlatformArtistRef: Codable, Hashable, Identifiable {
    var platformID: String
    var artistID: String
    var name: String
    var avatarURL: String?
    var trackCount: Int?
    var albumCount: Int?

    var id: String { "\(platformID):\(artistID)" }
}

struct PlatformSearchResult: Codable, Hashable {
    var tracks: [PlatformTrackRef] = []
    var playlists: [PlatformPlaylistRef] = []
    var artists: [PlatformArtistRef] = []
    /// Albums ride as playlist refs with playlistID "album:<id>".
    var albums: [PlatformPlaylistRef] = []
    var hasMore: Bool = false

    private enum CodingKeys: String, CodingKey {
        case tracks, playlists, artists, albums, hasMore
    }

    init(tracks: [PlatformTrackRef] = [], playlists: [PlatformPlaylistRef] = [],
         artists: [PlatformArtistRef] = [],
         albums: [PlatformPlaylistRef] = [],
         hasMore: Bool = false) {
        self.tracks = tracks
        self.playlists = playlists
        self.artists = artists
        self.albums = albums
        self.hasMore = hasMore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? container.decode([PlatformTrackRef].self, forKey: .tracks)) ?? []
        playlists = (try? container.decode([PlatformPlaylistRef].self, forKey: .playlists)) ?? []
        artists = (try? container.decode([PlatformArtistRef].self, forKey: .artists)) ?? []
        albums = (try? container.decode([PlatformPlaylistRef].self, forKey: .albums)) ?? []
        hasMore = (try? container.decode(Bool.self, forKey: .hasMore)) ?? false
    }
}

struct PlatformPlaylistRequest: Codable, Hashable {
    var playlistID: String
    var page: Int = 1
    var pageSize: Int = 100
}

struct PlatformPlaylistResult: Codable, Hashable {
    var playlist: PlatformPlaylistRef?
    var tracks: [PlatformTrackRef] = []
    var hasMore: Bool = false

    private enum CodingKeys: String, CodingKey { case playlist, tracks, hasMore }

    init(playlist: PlatformPlaylistRef? = nil, tracks: [PlatformTrackRef] = [],
         hasMore: Bool = false) {
        self.playlist = playlist
        self.tracks = tracks
        self.hasMore = hasMore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        playlist = try? container.decode(PlatformPlaylistRef.self, forKey: .playlist)
        tracks = (try? container.decode([PlatformTrackRef].self, forKey: .tracks)) ?? []
        hasMore = (try? container.decode(Bool.self, forKey: .hasMore)) ?? false
    }
}

struct PlatformComment: Codable, Hashable, Identifiable {
    var commentID: String
    var author: String
    var avatarURL: String?
    var content: String
    var likedCount: Int = 0
    /// Milliseconds since 1970, matching the NetEase comment shape.
    var timeMS: Int64?

    var id: String { commentID }

    private enum CodingKeys: String, CodingKey {
        case commentID, author, avatarURL, content, likedCount, timeMS
    }

    init(commentID: String, author: String, avatarURL: String? = nil,
         content: String, likedCount: Int = 0, timeMS: Int64? = nil) {
        self.commentID = commentID
        self.author = author
        self.avatarURL = avatarURL
        self.content = content
        self.likedCount = likedCount
        self.timeMS = timeMS
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commentID = (try? container.decode(String.self, forKey: .commentID)) ?? UUID().uuidString
        author = (try? container.decode(String.self, forKey: .author)) ?? ""
        avatarURL = try? container.decode(String.self, forKey: .avatarURL)
        content = (try? container.decode(String.self, forKey: .content)) ?? ""
        likedCount = (try? container.decode(Int.self, forKey: .likedCount)) ?? 0
        timeMS = try? container.decode(Int64.self, forKey: .timeMS)
    }
}

struct PlatformCommentsRequest: Codable, Hashable {
    var trackID: String
    var page: Int = 1
    var pageSize: Int = 20
}

struct PlatformCommentsResult: Codable, Hashable {
    var comments: [PlatformComment] = []
    var total: Int = 0
    var hasMore: Bool = false

    private enum CodingKeys: String, CodingKey { case comments, total, hasMore }

    init(comments: [PlatformComment] = [], total: Int = 0, hasMore: Bool = false) {
        self.comments = comments
        self.total = total
        self.hasMore = hasMore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        comments = (try? container.decode([PlatformComment].self, forKey: .comments)) ?? []
        total = (try? container.decode(Int.self, forKey: .total)) ?? comments.count
        hasMore = (try? container.decode(Bool.self, forKey: .hasMore)) ?? false
    }
}

struct PlatformLyricsRequest: Codable, Hashable {
    var trackID: String
    var title: String
    var artist: String
}

struct PlatformLyricsResult: Codable, Hashable {
    /// LRC lyric text.
    var lyric: String
    var translation: String?
    /// Word-by-word timing in NetEase `yrc` shape
    /// (`[startMs,durMs](wStartMs,wDurMs,0)word…`), when the
    /// owning platform ships it (Beta36: 汽水音乐). Plugins
    /// that do not send it simply omit the field.
    var verbatim: String?

    private enum CodingKeys: String, CodingKey {
        case lyric, translation, verbatim
    }

    init(lyric: String, translation: String? = nil,
         verbatim: String? = nil) {
        self.lyric = lyric
        self.translation = translation
        self.verbatim = verbatim
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lyric = (try? container.decode(String.self, forKey: .lyric)) ?? ""
        translation = try? container.decode(String.self, forKey: .translation)
        verbatim = try? container.decode(String.self, forKey: .verbatim)
    }
}

struct PlatformPlaybackURLRequest: Codable, Hashable {
    var trackID: String
    /// Kite quality key (`standard`/`higher`/`exhigh`/`lossless`/`hires`).
    var quality: String
}

struct PlatformPlaybackURLResult: Codable, Hashable {
    var url: String
    var quality: String?
}
